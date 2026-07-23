// Custom-type marshaling hooks — the Dart analogue of Go's `database/sql`
// Scanner and `driver.Valuer` interfaces.
//
// A user type that implements [ClickHouseValuer] can be appended to a batch: it
// renders itself to a value the target column can encode (int / String /
// DateTime / List / …). A type implementing [ClickHouseScannable] can absorb a
// value read from a result column via [Rows.scanInto].
//
// (For the client-side SQL bind path there is a separate hook,
// `ClickHouseStringable`, in bind.dart — that renders to a SQL literal, whereas
// these render to / from native column values.)

// Write side: converts a user type to a column-native value on batch append.
// Mirrors Go's `driver.Valuer`. Applied at the top level of each appended value.
abstract class ClickHouseValuer {
  // The value the column should encode (e.g. an `int`, `String`, `DateTime`,
  // `List`, `Map`, …). Return `null` to insert the column default.
  Object? toClickHouseValue();
}

// Read side: absorbs a value decoded from a result column. Mirrors Go's
// `sql.Scanner`. Construct an instance and pass it to `Rows.scanInto(col, dest)`
// (or `scanIntoByName`), which calls [scanClickHouse] with the decoded value.
abstract class ClickHouseScannable {
  void scanClickHouse(Object? value);
}

// Unwraps a [ClickHouseValuer] to its column-native value; passes anything else
// through unchanged. Used by the batch append paths.
Object? unwrapClickHouseValue(Object? value) =>
    value is ClickHouseValuer ? value.toClickHouseValue() : value;
