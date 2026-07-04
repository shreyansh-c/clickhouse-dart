// Array(T) — N levels of UInt64 cumulative offsets followed by inner column values.

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import '../protocol/server_context.dart';
import 'column.dart';
import 'registry.dart';

class ArrayColumn extends Column<List<Object?>> {
  @override
  final String name;

  final String _typeName;
  final int _depth;
  final Column<Object?> _inner;
  final List<List<int>> _offsets; // one list per depth level

  ArrayColumn._(this.name, this._typeName, this._depth, this._inner)
      : _offsets = List.generate(_depth, (_) => <int>[]);

  static ArrayColumn parse(
    String typeName,
    String columnName, [
    ServerContext sc = defaultServerContext,
  ]) {
    var typeStr = typeName;
    int depth = 0;
    while (typeStr.startsWith('Array(') && typeStr.endsWith(')')) {
      depth++;
      typeStr = typeStr.substring('Array('.length, typeStr.length - 1);
    }
    final inner = columnFromType(typeStr, columnName, sc);
    return ArrayColumn._(columnName, typeName, depth, inner);
  }

  @override
  String get type => _typeName;

  @override
  int get rowCount => _depth > 0 ? _offsets[0].length : 0;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    int currentRows = rows;
    for (int level = 0; level < _depth; level++) {
      for (int i = 0; i < currentRows; i++) {
        _offsets[level].add(await reader.readUInt64());
      }
      currentRows = _offsets[level].isEmpty ? 0 : _offsets[level].last;
    }
    await _inner.decode(reader, currentRows);
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final offsets in _offsets) {
      for (final offset in offsets) {
        buffer.writeInt64(offset);
      }
    }
    _inner.encode(buffer);
  }

  @override
  List<Object?> valueAt(int i) => _extractLevel(i, 0);

  List<Object?> _extractLevel(int row, int level) {
    final start = row > 0 ? _offsets[level][row - 1] : 0;
    final end = _offsets[level][row];
    if (level == _depth - 1) {
      return List.generate(end - start, (j) => _inner.valueAt(start + j));
    }
    return List.generate(end - start, (j) => _extractLevel(start + j, level + 1));
  }

  @override
  void reset() {
    for (final offsets in _offsets) {
      offsets.clear();
    }
    _inner.reset();
  }

  @override
  void addValue(Object? value) => _appendLevel(value, 0);

  void _appendLevel(Object? value, int level) {
    final list = (value as List<Object?>?) ?? const [];
    final prev = _offsets[level].isEmpty ? 0 : _offsets[level].last;
    _offsets[level].add(prev + list.length);
    if (level == _depth - 1) {
      for (final item in list) {
        _inner.addValue(item);
      }
    } else {
      for (final item in list) {
        _appendLevel(item, level + 1);
      }
    }
  }

  @override
  Future<void> readStatePrefix(ClickHouseReader reader) =>
      _inner.readStatePrefix(reader);

  @override
  void writeStatePrefix(ClickHouseBuffer buffer) =>
      _inner.writeStatePrefix(buffer);
}
