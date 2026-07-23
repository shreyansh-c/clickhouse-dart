// Abstract interface every column type must implement.

import '../protocol/buffer.dart';
import '../protocol/reader.dart';

// [T] is the Dart type [valueAt] returns for this column (e.g. `int` for
// `Int32Column`, `String` for `StringColumn`, `Object?` for the existential
// composites like Array/Tuple/Variant). Writes stay permissive — [addValue]
// takes `Object?` because many columns accept several input shapes (e.g. a
// Point takes a `(lon, lat)` record or a `[lon, lat]` list).
abstract class Column<T> {
  String get name;
  String get type;
  int get rowCount;

  // Decode reads `rows` values from the wire into this column's internal buffer.
  Future<void> decode(ClickHouseReader reader, int rows);

  // Encode writes the column's data to the buffer.
  void encode(ClickHouseBuffer buffer);

  // valueAt returns the Dart value at row index i.
  T valueAt(int i);

  // The Dart type [valueAt] produces for this column (the reified [T]). Mirrors
  // clickhouse-go's `ColumnType.ScanType()`. Composites report `Object?`.
  Type get scanType => T;

  // reset clears internal storage so the column can be reused.
  void reset();

  // addValue appends a single Dart value to this column (used for batch inserts).
  // Passing null adds a zero/default value for the column's type.
  void addValue(Object? value);

  // readStatePrefix / writeStatePrefix — hook for columns with custom serialization
  // (e.g. LowCardinality). Default is no-op; overridden by columns that need it.
  Future<void> readStatePrefix(ClickHouseReader reader) async {}
  void writeStatePrefix(ClickHouseBuffer buffer) {}
}
