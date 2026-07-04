// Unit tests for Rows navigation that need no server (in-memory Block).
import 'dart:async';

import 'package:clickhouse_dart/src/column/integers.dart';
import 'package:clickhouse_dart/src/column/string.dart';
import 'package:clickhouse_dart/src/protocol/block.dart';
import 'package:clickhouse_dart/src/rows.dart';
import 'package:test/test.dart';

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
  });
}
