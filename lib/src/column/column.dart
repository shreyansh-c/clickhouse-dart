// Abstract interface every column type must implement.

import '../protocol/buffer.dart';
import '../protocol/reader.dart';

abstract class Column {
  String get name;
  String get type;
  int get rowCount;

  // Decode reads `rows` values from the wire into this column's internal buffer.
  Future<void> decode(ClickHouseReader reader, int rows);

  // Encode writes the column's data to the buffer.
  void encode(ClickHouseBuffer buffer);

  // valueAt returns the Dart value at row index i.
  dynamic valueAt(int i);

  // reset clears internal storage so the column can be reused.
  void reset();

  // addValue appends a single Dart value to this column (used for batch inserts).
  // Passing null adds a zero/default value for the column's type.
  void addValue(dynamic value);

  // readStatePrefix / writeStatePrefix — hook for columns with custom serialization
  // (e.g. LowCardinality). Default is no-op; overridden by columns that need it.
  Future<void> readStatePrefix(ClickHouseReader reader) async {}
  void writeStatePrefix(ClickHouseBuffer buffer) {}
}
