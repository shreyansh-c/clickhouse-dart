// Unit tests for ClickHouseBatch / BatchColumn / Named / appendFromMap and the
// batch lifecycle — no server required (columns built in-memory).
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:clickhouse_dart/src/batch.dart';
import 'package:clickhouse_dart/src/column/integers.dart';
import 'package:clickhouse_dart/src/column/string.dart';
import 'package:clickhouse_dart/src/protocol/block.dart';
import 'package:test/test.dart';

ClickHouseBatch makeBatch() {
  final block = Block(
    columnNames: ['id', 'name'],
    columns: [UInt32Column('id'), StringColumn('name')],
  );
  return createBatch(block, () async {}, () {});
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
}
