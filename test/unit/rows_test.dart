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
}
