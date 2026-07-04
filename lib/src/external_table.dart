// ExternalTable sends temporary in-memory data alongside a query.
// Usage:
//   final tbl = ExternalTable('my_ids');
//   tbl.addColumn('id', 'UInt32');
//   tbl.addRow([1]);
//   tbl.addRow([2]);
//   await conn.query('SELECT * FROM t WHERE id IN my_ids', externalTables: [tbl]);

import 'column/registry.dart';
import 'protocol/block.dart';

class ExternalTable {
  final String name;
  final Block _block = Block();

  ExternalTable(this.name);

  // Adds a column with a ClickHouse type string, e.g. 'UInt32' or 'String'.
  void addColumn(String colName, String typeName) {
    _block.addColumn(colName, columnFromType(typeName, colName));
  }

  // Appends a row; values must match the column order added via [addColumn].
  void addRow(List<Object?> values) {
    if (values.length != _block.columns.length) {
      throw ArgumentError(
          'ExternalTable "$name": expected ${_block.columns.length} values, got ${values.length}');
    }
    for (int i = 0; i < values.length; i++) {
      _block.columns[i].addValue(values[i]);
    }
  }

  Block get block => _block;

  String get structure {
    final parts = <String>[];
    for (int i = 0; i < _block.columns.length; i++) {
      parts.add('${_block.columnNames[i]} ${_block.columns[i].type}');
    }
    return parts.join(', ');
  }
}
