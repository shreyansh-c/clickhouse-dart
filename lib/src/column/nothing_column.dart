// Nothing — ClickHouse null-type. Stores zero bytes; every row is null.

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

class NothingColumn extends Column<Object?> {
  @override
  final String name;

  int _rowCount = 0;

  NothingColumn(this.name);

  @override
  String get type => 'Nothing';
  @override
  int get rowCount => _rowCount;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    _rowCount = rows;
  }

  @override
  void encode(ClickHouseBuffer buffer) {}

  @override
  Object? valueAt(int i) => null;
  @override
  void reset() => _rowCount = 0;
  @override
  void addValue(Object? value) => _rowCount++;
}
