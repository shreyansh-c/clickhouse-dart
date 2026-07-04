// SimpleAggregateFunction(fn, T) — delegates everything to the inner column T.

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import '../protocol/server_context.dart';
import 'column.dart';
import 'map_column.dart' show splitTopLevelParams;
import 'registry.dart';

class SimpleAggregateFunctionColumn extends Column<Object?> {
  @override
  final String name;
  @override
  final String type;
  final Column<Object?> _inner;

  SimpleAggregateFunctionColumn(this.name, this.type, this._inner);

  static SimpleAggregateFunctionColumn parse(
    String typeName,
    String colName, [
    ServerContext sc = defaultServerContext,
  ]) {
    // typeName = 'SimpleAggregateFunction(fn, T)'
    final inner = typeName.substring(
        'SimpleAggregateFunction('.length, typeName.length - 1);
    final params = splitTopLevelParams(inner);
    if (params.length < 2) {
      throw ArgumentError('Invalid SimpleAggregateFunction type: $typeName');
    }
    final baseTypeName = params[1].trim();
    return SimpleAggregateFunctionColumn(
      colName,
      typeName,
      columnFromType(baseTypeName, colName, sc),
    );
  }

  @override
  int get rowCount => _inner.rowCount;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) =>
      _inner.decode(reader, rows);

  @override
  void encode(ClickHouseBuffer buffer) => _inner.encode(buffer);

  @override
  Object? valueAt(int i) => _inner.valueAt(i);

  @override
  void reset() => _inner.reset();

  @override
  void addValue(Object? value) => _inner.addValue(value);

  @override
  Future<void> readStatePrefix(ClickHouseReader reader) =>
      _inner.readStatePrefix(reader);

  @override
  void writeStatePrefix(ClickHouseBuffer buffer) =>
      _inner.writeStatePrefix(buffer);
}
