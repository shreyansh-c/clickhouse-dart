// Unit tests for ExternalTable construction (no server).
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

void main() {
  test('builds a Block with the declared columns', () {
    final tbl = ExternalTable('my_ids')
      ..addColumn('id', 'UInt32')
      ..addColumn('label', 'String');
    expect(tbl.block.columns.length, equals(2));
    expect(tbl.block.columnNames, equals(['id', 'label']));
  });

  test('addRow appends rows to the block', () {
    final tbl = ExternalTable('my_ids')..addColumn('id', 'UInt32');
    tbl.addRow([1]);
    tbl.addRow([2]);
    expect(tbl.block.rows, equals(2));
  });

  test('addRow rejects a mismatched value count', () {
    final tbl = ExternalTable('t')..addColumn('x', 'UInt32');
    expect(() => tbl.addRow([1, 2]), throwsArgumentError);
  });

  test('name is preserved', () {
    expect(ExternalTable('filter_ids').name, equals('filter_ids'));
  });

  test('structure renders "name Type, ..." DDL form', () {
    final tbl = ExternalTable('my_ids')
      ..addColumn('id', 'UInt32')
      ..addColumn('name', 'String');
    expect(tbl.structure, equals('id UInt32, name String'));
  });
}
