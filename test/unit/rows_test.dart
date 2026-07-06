// Unit tests for Rows navigation that need no server (in-memory Block).
import 'dart:async';

import 'package:clickhouse_dart/src/column/integers.dart';
import 'package:clickhouse_dart/src/column/registry.dart';
import 'package:clickhouse_dart/src/column/string.dart';
import 'package:clickhouse_dart/src/protocol/block.dart';
import 'package:clickhouse_dart/src/rows.dart';
import 'package:test/test.dart';

Stream<Block> _closedStream() => (StreamController<Block>()..close()).stream;

Rows makeRows() {
  final idCol = UInt32Column('id')
    ..addValue(1)
    ..addValue(2);
  final nameCol = StringColumn('name')
    ..addValue('Alice')
    ..addValue('Bob');
  final block = Block(columnNames: ['id', 'name'], columns: [idCol, nameCol]);
  final ctrl = StreamController<Block>()..close();
  return Rows(firstBlock: block, stream: ctrl.stream);
}

void main() {
  group('Rows.scanStruct', () {
    test('maps the current row to a typed record via a factory', () async {
      final rows = makeRows();
      expect(await rows.next(), isTrue);
      final r =
          rows.scanStruct((m) => (id: m['id'] as int, name: m['name'] as String));
      expect(r.id, equals(1));
      expect(r.name, equals('Alice'));
      await rows.close();
    });

    test('advances across rows', () async {
      final rows = makeRows();
      await rows.next();
      await rows.next();
      final r =
          rows.scanStruct((m) => (id: m['id'] as int, name: m['name'] as String));
      expect(r.id, equals(2));
      expect(r.name, equals('Bob'));
      await rows.close();
    });

    test('the factory receives every column', () async {
      final rows = makeRows();
      await rows.next();
      final keys = <String>[];
      rows.scanStruct((m) {
        keys.addAll(m.keys);
        return null;
      });
      await rows.close();
      expect(keys, containsAll(['id', 'name']));
    });
  });

  group('Rows typed access', () {
    test('get<T> / getByName<T> return the typed value', () async {
      final rows = makeRows();
      await rows.next();
      expect(rows.get<int>(0), equals(1));
      expect(rows.get<String>(1), equals('Alice'));
      expect(rows.getByName<int>('id'), equals(1));
      expect(rows.getByName<String>('name'), equals('Alice'));
      await rows.close();
    });

    test('get<T> throws on the wrong type', () async {
      final rows = makeRows();
      await rows.next();
      expect(() => rows.get<String>(0), throwsA(isA<TypeError>()));
      await rows.close();
    });

    test('tryGet<T> returns a nullable value', () async {
      final rows = makeRows();
      await rows.next();
      expect(rows.tryGet<int>(0), equals(1));
      expect(rows.tryGetByName<String>('name'), equals('Alice'));
      await rows.close();
    });

    test('operator [] by index and by name', () async {
      final rows = makeRows();
      await rows.next();
      expect(rows[0], equals(1));
      expect(rows['name'], equals('Alice'));
      expect(() => rows[3.14], throwsArgumentError);
      await rows.close();
    });

    test('row2 destructures into a typed record', () async {
      final rows = makeRows();
      await rows.next();
      final (id, name) = rows.row2<int, String>();
      expect(id, equals(1));
      expect(name, equals('Alice'));
      await rows.close();
    });

    test('row3 / row4 destructure the leading columns', () async {
      final block = Block(columnNames: [
        'a', 'b', 'c', 'd'
      ], columns: [
        UInt32Column('a')..addValue(1),
        StringColumn('b')..addValue('x'),
        UInt32Column('c')..addValue(3),
        StringColumn('d')..addValue('y'),
      ]);
      final rows = Rows(firstBlock: block, stream: _closedStream());
      await rows.next();
      expect(rows.row3<int, String, int>(), equals((1, 'x', 3)));
      expect(rows.row4<int, String, int, String>(), equals((1, 'x', 3, 'y')));
      await rows.close();
    });
  });

  group('Rows metadata + scan', () {
    test('columnTypes parses nullability + precision/scale', () async {
      final block = Block(columnNames: [
        'd', 'ts', 'n'
      ], columns: [
        columnFromType('Decimal(10, 2)', 'd')..addValue('1.5'),
        columnFromType("DateTime64(3, 'UTC')", 'ts')..addValue(DateTime.utc(2021)),
        columnFromType('Nullable(Int32)', 'n')..addValue(null),
      ]);
      final rows = Rows(firstBlock: block, stream: _closedStream());
      final types = rows.columnTypes;
      expect(types[0].precision, equals(10));
      expect(types[0].scale, equals(2));
      expect(types[0].nullable, isFalse);
      expect(types[1].precision, equals(3)); // DateTime64 scale
      expect(types[2].nullable, isTrue);
      expect(types[0].toString(), contains('Decimal'));
      await rows.close();
    });

    test('scan fills a destination; length mismatch throws', () async {
      final rows = makeRows();
      await rows.next();
      final dest = List<Object?>.filled(2, null);
      rows.scan(dest);
      expect(dest, equals([1, 'Alice']));
      expect(() => rows.scan([null]), throwsArgumentError);
      await rows.close();
    });

    test('toMap / currentRow / valueByName (+ unknown column)', () async {
      final rows = makeRows();
      await rows.next();
      expect(rows.toMap(), equals({'id': 1, 'name': 'Alice'}));
      expect(rows.currentRow, equals([1, 'Alice']));
      expect(rows.valueByName('name'), equals('Alice'));
      expect(() => rows.valueByName('nope'), throwsArgumentError);
      await rows.close();
    });
  });

  group('Rows lifecycle', () {
    test('hasData / isClosed track navigation state', () async {
      final rows = makeRows();
      expect(rows.isClosed, isFalse);
      expect(rows.hasData, isFalse); // before the first next()
      await rows.next();
      expect(rows.hasData, isTrue);
      await rows.close();
      expect(rows.isClosed, isTrue);
    });

    test('iterates across multiple stream blocks', () async {
      final b1 =
          Block(columnNames: ['id'], columns: [UInt32Column('id')..addValue(1)]);
      final b2 = Block(
          columnNames: ['id'],
          columns: [UInt32Column('id')..addValue(2)..addValue(3)]);
      final ctrl = StreamController<Block>();
      final rows = Rows(firstBlock: b1, stream: ctrl.stream);
      ctrl..add(b2)..close();
      final seen = <int>[];
      while (await rows.next()) {
        seen.add(rows.get<int>(0));
      }
      expect(seen, equals([1, 2, 3]));
      expect(await rows.next(), isFalse); // idempotent after drain
    });

    test('setOnClose fires exactly once (close is idempotent)', () async {
      final rows = makeRows();
      var closed = 0;
      rows.setOnClose(() => closed++);
      await rows.next();
      await rows.close();
      await rows.close();
      expect(closed, equals(1));
    });

    test('totals returns the totals-block row when present', () async {
      final totalsBlock = Block(columnNames: [
        'id', 'name'
      ], columns: [
        UInt32Column('id')..addValue(99),
        StringColumn('name')..addValue('TOTAL'),
      ]);
      final rows = Rows(
        firstBlock: Block(
            columnNames: ['id', 'name'],
            columns: [UInt32Column('id')..addValue(1), StringColumn('name')..addValue('a')]),
        stream: _closedStream(),
        totalsBlockProvider: () => totalsBlock,
      );
      expect(rows.totals, equals({'id': 99, 'name': 'TOTAL'}));
      await rows.close();
    });

    test('totals is null without a provider', () async {
      final rows = makeRows();
      expect(rows.totals, isNull);
      await rows.close();
    });
  });
}
