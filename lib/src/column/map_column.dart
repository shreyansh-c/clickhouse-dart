// Map(K,V) — Int64 cumulative offsets per row, then keys column, then values column.

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import '../protocol/server_context.dart';
import 'column.dart';
import 'registry.dart';

class MapColumn extends Column<Map<Object?, Object?>> {
  @override
  final String name;

  final String _typeName;
  final Column<Object?> _keys;
  final Column<Object?> _values;
  final List<int> _offsets = []; // cumulative key-value counts per row

  MapColumn(this.name, this._typeName, this._keys, this._values);

  static MapColumn parse(
    String typeName,
    String columnName, [
    ServerContext sc = defaultServerContext,
  ]) {
    final inner = typeName.substring('Map('.length, typeName.length - 1);
    final parts = splitTopLevelParams(inner);
    if (parts.length != 2) {
      throw ArgumentError('Map type must have exactly 2 type params: $typeName');
    }
    final kCol = columnFromType(parts[0], columnName, sc);
    final vCol = columnFromType(parts[1], columnName, sc);
    return MapColumn(columnName, typeName, kCol, vCol);
  }

  @override
  String get type => _typeName;

  @override
  int get rowCount => _offsets.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    for (int i = 0; i < rows; i++) {
      _offsets.add(await reader.readInt64());
    }
    final size = _offsets.isEmpty ? 0 : _offsets.last;
    await _keys.decode(reader, size);
    await _values.decode(reader, size);
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final offset in _offsets) {
      buffer.writeInt64(offset);
    }
    _keys.encode(buffer);
    _values.encode(buffer);
  }

  @override
  Map<Object?, Object?> valueAt(int i) {
    final start = i > 0 ? _offsets[i - 1] : 0;
    final end = _offsets[i];
    final result = <Object?, Object?>{};
    for (int j = start; j < end; j++) {
      result[_keys.valueAt(j)] = _values.valueAt(j);
    }
    return result;
  }

  @override
  void reset() {
    _offsets.clear();
    _keys.reset();
    _values.reset();
  }

  @override
  void addValue(Object? value) {
    final map = (value as Map<Object?, Object?>?) ?? const {};
    final prev = _offsets.isEmpty ? 0 : _offsets.last;
    _offsets.add(prev + map.length);
    for (final entry in map.entries) {
      _keys.addValue(entry.key);
      _values.addValue(entry.value);
    }
  }

  @override
  Future<void> readStatePrefix(ClickHouseReader reader) async {
    await _keys.readStatePrefix(reader);
    await _values.readStatePrefix(reader);
  }

  @override
  void writeStatePrefix(ClickHouseBuffer buffer) {
    _keys.writeStatePrefix(buffer);
    _values.writeStatePrefix(buffer);
  }
}

// Splits a type param string at top-level commas (ignoring commas inside parens).
List<String> splitTopLevelParams(String s) {
  final result = <String>[];
  int depth = 0;
  int start = 0;
  for (int i = 0; i < s.length; i++) {
    switch (s[i]) {
      case '(':
        depth++;
      case ')':
        depth--;
      case ',':
        if (depth == 0) {
          result.add(s.substring(start, i).trim());
          start = i + 1;
        }
    }
  }
  if (start < s.length) {
    result.add(s.substring(start).trim());
  }
  return result;
}
