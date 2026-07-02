// struct↔row mapping via the
// closure-based appendStruct / scanStruct (no runtime reflection).
import 'dart:async';

import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:clickhouse_dart/src/batch.dart';
import 'package:clickhouse_dart/src/column/integers.dart';
import 'package:clickhouse_dart/src/column/string.dart';
import 'package:clickhouse_dart/src/protocol/block.dart';
import 'package:test/test.dart';

class Person {
  final int id;
  final String name;
  Person(this.id, this.name);
}

ClickHouseBatch makeBatch() => createBatch(
      Block(columnNames: ['id', 'name'],
          columns: [UInt32Column('id'), StringColumn('name')]),
      () async {},
      () {},
    );

Rows makeRows() {
  final id = UInt32Column('id')..addValue(7);
  final name = StringColumn('name')..addValue('Grace');
  final ctrl = StreamController<Block>()..close();
  return Rows(
    firstBlock: Block(columnNames: ['id', 'name'], columns: [id, name]),
    stream: ctrl.stream,
  );
}

void main() {
  test('appendStruct maps an object to a row via toMap', () {
    final batch = makeBatch();
    batch.appendStruct(Person(1, 'Alice'),
        (p) => {'id': p.id, 'name': p.name});
    batch.appendStruct(Person(2, 'Bob'), (p) => {'id': p.id, 'name': p.name});
    expect(batch.rows, equals(2));
  });

  test('scanStruct maps the current row to an object via factory', () async {
    final rows = makeRows();
    expect(await rows.next(), isTrue);
    final p = rows.scanStruct(
        (m) => Person(m['id'] as int, m['name'] as String));
    await rows.close();
    expect(p.id, equals(7));
    expect(p.name, equals('Grace'));
  });
}
