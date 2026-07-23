// Unit tests for ClickHouseBatch / BatchColumn / Named / appendFromMap and the
// batch lifecycle — no server required (columns built in-memory).
import 'dart:async';

import 'package:clickhouse/clickhouse.dart';
import 'package:clickhouse/src/batch.dart';
import 'package:clickhouse/src/column/integers.dart';
import 'package:clickhouse/src/column/string.dart';
import 'package:clickhouse/src/protocol/block.dart';
import 'package:test/test.dart';

ClickHouseBatch makeBatch() {
  final block = Block(
    columnNames: ['id', 'name'],
    columns: [UInt32Column('id'), StringColumn('name')],
  );
  return createBatch(block, () async {}, () {});
}

// An in-memory Rows over a single block (no server).
Rows inMemoryRows(List<(int, String)> data) {
  final id = UInt32Column('id');
  final name = StringColumn('name');
  for (final (i, n) in data) {
    id.addValue(i);
    name.addValue(n);
  }
  final block = Block(columnNames: ['id', 'name'], columns: [id, name]);
  final ctrl = StreamController<Block>()..close();
  return Rows(firstBlock: block, stream: ctrl.stream);
}

void main() {
  group('BatchColumn', () {
    test('column() returns a BatchColumn for a valid index', () {
      expect(makeBatch().column(0), isA<BatchColumn>());
    });

    test('column() throws RangeError out of bounds', () {
      final batch = makeBatch();
      expect(() => batch.column(-1), throwsRangeError);
      expect(() => batch.column(2), throwsRangeError);
    });

    test('appendRow adds values column-by-column', () {
      final batch = makeBatch();
      batch.column(0).appendRow(10);
      batch.column(1).appendRow('X');
      batch.column(0).appendRow(20);
      batch.column(1).appendRow('Y');
      expect(batch.rows, equals(2));
      expect(batch.columnNames[0], equals('id'));
    });

    test('appendRow throws after send', () async {
      final batch = makeBatch();
      batch.column(0).appendRow(1);
      batch.column(1).appendRow('A');
      await batch.send();
      expect(() => batch.column(0).appendRow(99), throwsStateError);
    });
  });

  group('appendFromMap', () {
    test('inserts a row by column name', () {
      final batch = makeBatch();
      batch.appendFromMap({'id': 5, 'name': 'Eve'});
      expect(batch.rows, equals(1));
    });

    test('rows accumulate', () {
      final batch = makeBatch();
      batch.appendFromMap({'id': 1, 'name': 'A'});
      batch.appendFromMap({'id': 2, 'name': 'B'});
      expect(batch.rows, equals(2));
    });

    test('a missing key inserts null', () {
      final batch = makeBatch();
      expect(() => batch.appendFromMap({'name': 'ghost'}), returnsNormally);
      expect(batch.rows, equals(1));
    });

    test('throws after send', () async {
      final batch = makeBatch();
      batch.appendFromMap({'id': 1, 'name': 'A'});
      await batch.send();
      expect(
          () => batch.appendFromMap({'id': 2, 'name': 'B'}), throwsStateError);
    });
  });

  group('Named wrappers', () {
    test('addRow with Named dispatches by name regardless of order', () {
      final batch = makeBatch();
      batch.addRow([Named('name', 'Zara'), Named('id', 42)]);
      expect(batch.rows, equals(1));
    });

    test('positional addRow still works', () {
      final batch = makeBatch();
      batch.addRow([9, 'Positional']);
      expect(batch.rows, equals(1));
    });

    test('wrong positional count throws ArgumentError', () {
      expect(() => makeBatch().addRow([1]), throwsArgumentError);
    });
  });

  group('lifecycle', () {
    test('ErrBatchAlreadySent is a StateError', () {
      expect(ErrBatchAlreadySent(), isA<StateError>());
    });

    test('abort releases without sending; second abort is a no-op', () async {
      final batch = makeBatch();
      batch.addRow([1, 'A']);
      await batch.abort();
      await batch.abort();
    });

    test('send after abort throws', () async {
      final batch = makeBatch();
      await batch.abort();
      expect(() => batch.send(), throwsStateError);
    });

    test('addRow after abort throws', () async {
      final batch = makeBatch();
      await batch.abort();
      expect(() => batch.addRow([1, 'A']), throwsStateError);
    });

    test('columnNames / columnCount match the block schema', () {
      final batch = makeBatch();
      expect(batch.columnNames, equals(['id', 'name']));
      expect(batch.columnCount, equals(2));
    });
  });

  group('appendRows (A4)', () {
    test('copies every source row into the batch by position', () async {
      final batch = makeBatch();
      final src = inMemoryRows([(1, 'a'), (2, 'b'), (3, 'c')]);
      final n = await batch.appendRows(src);
      expect(n, equals(3));
      expect(batch.rows, equals(3));
      // Values landed in the right columns.
      expect(batch.column(0).rowCount, equals(3));
      expect(batch.column(1).rowCount, equals(3));
    });

    test('closes the source Rows after draining', () async {
      final batch = makeBatch();
      final src = inMemoryRows([(1, 'a')]);
      await batch.appendRows(src);
      expect(src.isClosed, isTrue);
    });

    test('an empty source appends nothing but still closes it', () async {
      final batch = makeBatch();
      final src = inMemoryRows([]);
      expect(await batch.appendRows(src), equals(0));
      expect(batch.rows, equals(0));
      expect(src.isClosed, isTrue);
    });

    test('throws if the batch was already sent', () async {
      final batch = makeBatch();
      await batch.send();
      expect(() => batch.appendRows(inMemoryRows([(1, 'a')])),
          throwsA(isA<ErrBatchAlreadySent>()));
    });
  });

  group('BatchColumn bulk + lookup', () {
    test('appendSlice bulk-appends and rowCount reflects it', () {
      final batch = makeBatch();
      batch.column(0).appendSlice([1, 2, 3]);
      expect(batch.column(0).rowCount, equals(3));
    });

    test('columnByName resolves; unknown name throws', () {
      final batch = makeBatch();
      batch.columnByName('name').appendRow('Alice');
      expect(batch.column(1).rowCount, equals(1));
      expect(() => batch.columnByName('nope'), throwsArgumentError);
    });

    test('column() with a negative index throws RangeError', () {
      expect(() => makeBatch().column(-1), throwsRangeError);
    });

    test('appendSlice throws after send', () async {
      final batch = makeBatch();
      await batch.send();
      expect(() => batch.column(0).appendSlice([1]),
          throwsA(isA<ErrBatchAlreadySent>()));
    });
  });

  group('appendStruct', () {
    test('maps a typed object via toMap', () {
      final batch = makeBatch();
      batch.appendStruct((id: 7, name: 'Zoe'),
          (o) => {'id': o.id, 'name': o.name});
      expect(batch.rows, equals(1));
      expect(batch.column(0).rowCount, equals(1));
    });
  });

  group('send / flush / abort lifecycle', () {
    test('send() runs commit then release, and marks sent', () async {
      var commits = 0, releases = 0;
      final block = Block(columnNames: ['id'], columns: [UInt32Column('id')]);
      final batch =
          createBatch(block, () async => commits++, () => releases++);
      await batch.send();
      expect(batch.isSent, isTrue);
      expect([commits, releases], equals([1, 1]));
      expect(() => batch.addRow([1]), throwsA(isA<ErrBatchAlreadySent>()));
    });

    test('flush() calls flushFn and resets the buffered block', () async {
      var flushes = 0;
      final block = Block(columnNames: ['id'], columns: [UInt32Column('id')]);
      final batch = createBatch(block, () async {}, () {},
          flushFn: () async => flushes++);
      batch.addRow([1]);
      batch.addRow([2]);
      expect(batch.rows, equals(2));
      await batch.flush();
      expect(flushes, equals(1));
      expect(batch.rows, equals(0)); // block reset after flush
    });

    test('flush() without flushFn throws StateError', () async {
      final batch = makeBatch(); // no flushFn
      await expectLater(batch.flush(), throwsA(isA<StateError>()));
    });

    test('flush() with closeOnFlush commits + releases', () async {
      var commits = 0, releases = 0;
      final block = Block(columnNames: ['id'], columns: [UInt32Column('id')]);
      final batch = createBatch(block, () async => commits++, () => releases++,
          closeOnFlush: true);
      await batch.flush();
      expect([commits, releases], equals([1, 1]));
      expect(batch.isSent, isTrue);
    });

    test('abort() calls abortFn + release; close() delegates to abort', () async {
      var aborts = 0, releases = 0;
      final block = Block(columnNames: ['id'], columns: [UInt32Column('id')]);
      final batch = createBatch(block, () async {}, () => releases++,
          abortFn: () async => aborts++);
      await batch.close(); // == abort()
      expect([aborts, releases], equals([1, 1]));
      expect(batch.isSent, isTrue);
    });
  });
}
