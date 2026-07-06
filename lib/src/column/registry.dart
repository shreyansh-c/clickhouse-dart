// Type.Column()
// Maps a ClickHouse type string to a Column implementation.

import '../protocol/server_context.dart';
import 'array_column.dart';
import 'bfloat16.dart';
import 'bool_column.dart';
import 'column.dart';
import 'date.dart';
import 'date32.dart';
import 'datetime.dart';
import 'decimal.dart';
import 'dynamic_column.dart';
import 'enum_column.dart';
import 'fixed_string.dart';
import 'float.dart';
import 'geo.dart';
import 'integers.dart';
import 'interval.dart';
import 'ipv4.dart';
import 'ipv6.dart';
import 'json_column.dart';
import 'low_cardinality_column.dart';
import 'map_column.dart';
import 'nothing_column.dart';
import 'nullable.dart';
import 'qbit_column.dart';
import 'simple_aggregate_function.dart';
import 'string.dart';
import 'time_column.dart';
import 'tuple_column.dart';
import 'uuid.dart';
import 'variant_column.dart';

// columnFromType — primary column factory.
//
// [sc] carries server-negotiated context (timezone, version) used by columns
// like `DateTime`, `DateTime64`, `Dynamic`, and `JSON`. Defaults to a UTC
// revision-0 context for tests / direct construction.
Column<Object?> columnFromType(
  String typeName,
  String columnName, [
  ServerContext sc = defaultServerContext,
]) {
  switch (typeName) {
    case 'String':
      return StringColumn(columnName);
    case 'UInt8':
      return UInt8Column(columnName);
    case 'UInt16':
      return UInt16Column(columnName);
    case 'UInt32':
      return UInt32Column(columnName);
    case 'UInt64':
      return UInt64Column(columnName);
    case 'Int8':
      return Int8Column(columnName);
    case 'Int16':
      return Int16Column(columnName);
    case 'Int32':
      return Int32Column(columnName);
    case 'Int64':
      return Int64Column(columnName);
    case 'UInt128':
      return UInt128Column(columnName);
    case 'Int128':
      return Int128Column(columnName);
    case 'UInt256':
      return UInt256Column(columnName);
    case 'Int256':
      return Int256Column(columnName);
    case 'Float32':
      return Float32Column(columnName);
    case 'Float64':
      return Float64Column(columnName);
    case 'BFloat16':
      return BFloat16Column(columnName);
    case 'Bool':
    case 'Boolean':
      return BoolColumn(columnName);
    case 'Date':
      return DateColumn(columnName);
    case 'Date32':
      return Date32Column(columnName);
    case 'UUID':
      return UUIDColumn(columnName);
    case 'IPv4':
      return IPv4Column(columnName);
    case 'IPv6':
      return IPv6Column(columnName);
    // Geo types: Ring/LineString/Polygon/MultiLineString/MultiPolygon are
    // Array-based composites delegating to Array(Point) recursively.
    case 'Point':
      return PointColumn(columnName);
    case 'Ring':
      return ArrayColumn.parse('Array(Point)', columnName, sc);
    case 'LineString':
      return ArrayColumn.parse('Array(Point)', columnName, sc);
    case 'Polygon':
      return ArrayColumn.parse('Array(Ring)', columnName, sc);
    case 'MultiLineString':
      return ArrayColumn.parse('Array(LineString)', columnName, sc);
    case 'MultiPolygon':
      return ArrayColumn.parse('Array(Polygon)', columnName, sc);
    case 'SharedVariant':
      return SharedVariantColumn(columnName);
    case 'Dynamic':
      return DynamicColumn(columnName, 'Dynamic', sc);
    // Interval kinds (all 11)
    case 'IntervalNanosecond':
    case 'IntervalMicrosecond':
    case 'IntervalMillisecond':
    case 'IntervalSecond':
    case 'IntervalMinute':
    case 'IntervalHour':
    case 'IntervalDay':
    case 'IntervalWeek':
    case 'IntervalMonth':
    case 'IntervalQuarter':
    case 'IntervalYear':
      return IntervalColumn(columnName, typeName);
    case 'Time':
      return TimeColumn(columnName);
    case 'JSON':
      return JSONColumn(columnName, 'JSON', sc);
  }

  if (typeName == 'Nothing') {
    return NothingColumn(columnName);
  }
  // Object('JSON') — deprecated alias for old JSON type; map to JSONColumn.
  if (typeName == "Object('json')" ||
      typeName == "Object('JSON')" ||
      typeName.startsWith('Object(')) {
    return JSONColumn(columnName, typeName, sc);
  }
  // Parameterized JSON with typed paths / hints, e.g.
  // `JSON(a Int32, `b.c` String, max_dynamic_paths=16, SKIP x)`.
  if (typeName.startsWith('JSON(')) {
    return JSONColumn(columnName, typeName, sc);
  }
  // Nested(col1 Type1, col2 Type2, ...) → Array(Tuple(col1 Type1, col2 Type2, ...))
  if (typeName.startsWith('Nested(')) {
    final inner = typeName.substring('Nested('.length, typeName.length - 1);
    return columnFromType('Array(Tuple($inner))', columnName, sc);
  }
  if (typeName.startsWith('Time64(')) {
    return Time64Column.parse(typeName, columnName);
  }
  if (typeName.startsWith('Dynamic(')) {
    return DynamicColumn(columnName, typeName, sc);
  }
  if (typeName.startsWith('Variant(')) {
    return VariantColumn.parse(typeName, columnName, sc);
  }
  if (typeName.startsWith('QBit(')) {
    return QBitColumn(columnName, typeName);
  }
  if (typeName.startsWith('FixedString(')) {
    return FixedStringColumn.parse(typeName, columnName);
  }
  if (typeName.startsWith('Nullable(')) {
    final innerType = typeName.substring('Nullable('.length, typeName.length - 1);
    // 5D-40: ClickHouse rejects Nullable(Nullable(T)) and Nullable(LowCardinality(...)).
    if (innerType.startsWith('Nullable(')) {
      throw ArgumentError(
          'clickhouse: Nullable(Nullable(T)) is not allowed: "$typeName"');
    }
    if (innerType.startsWith('LowCardinality(')) {
      throw ArgumentError(
          'clickhouse: Nullable(LowCardinality(T)) is not allowed; use LowCardinality(Nullable(T))');
    }
    final inner = columnFromType(innerType, columnName, sc);
    return NullableColumn(columnName, inner);
  }
  if (typeName.startsWith('DateTime64(')) {
    return DateTime64Column.parse(typeName, columnName, sc);
  }
  if (typeName.startsWith('DateTime')) {
    return DateTimeColumn.parse(typeName, columnName, sc);
  }
  if (typeName.startsWith('Enum8(')) {
    return Enum8Column(columnName, typeName);
  }
  if (typeName.startsWith('Enum16(')) {
    return Enum16Column(columnName, typeName);
  }
  if (typeName.startsWith('Array(')) {
    return ArrayColumn.parse(typeName, columnName, sc);
  }
  if (typeName.startsWith('LowCardinality(')) {
    final innerType =
        typeName.substring('LowCardinality('.length, typeName.length - 1);
    // 5D-40: ClickHouse forbids nested LowCardinality.
    if (innerType.startsWith('LowCardinality(')) {
      throw ArgumentError(
          'clickhouse: LowCardinality(LowCardinality(T)) is not allowed: "$typeName"');
    }
    if (innerType.startsWith('Nullable(')) {
      final baseType =
          innerType.substring('Nullable('.length, innerType.length - 1);
      return LowCardinalityColumn(
          columnName, typeName, columnFromType(baseType, columnName, sc), true);
    }
    return LowCardinalityColumn(columnName, typeName,
        columnFromType(innerType, columnName, sc), false);
  }
  if (typeName.startsWith('Map(')) {
    return MapColumn.parse(typeName, columnName, sc);
  }
  if (typeName.startsWith('Tuple(')) {
    return TupleColumn.parse(typeName, columnName, sc);
  }
  if (typeName.startsWith('Decimal(')) {
    return DecimalColumn.parse(typeName, columnName);
  }
  if (typeName.startsWith('SimpleAggregateFunction(')) {
    return SimpleAggregateFunctionColumn.parse(typeName, columnName, sc);
  }

  throw UnsupportedColumnTypeException(typeName);
}

class UnsupportedColumnTypeException implements Exception {
  final String typeName;
  const UnsupportedColumnTypeException(this.typeName);
  @override
  String toString() => 'clickhouse: unsupported column type "$typeName"';
}
