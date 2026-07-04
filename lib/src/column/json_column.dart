// ClickHouse JSON column supports three wire serializations:
//   v0 — deprecated Object('JSON') tuple form (legacy).
//   v1 — String-mode: each row is a single JSON-encoded string.
//   v3 — Object-mode (current, ClickHouse 24.x+): rows are split across
//        typed paths + dynamic-path sub-columns. Dart returns each row as
//        a `Map<String, Object?>` keyed by path.

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import '../protocol/server_context.dart';
import 'column.dart';
import 'dynamic_column.dart';
import 'registry.dart';

// JSON serialization versions on the wire:
//   0 = deprecated object mode
//   1 = string mode
//   3 = object mode
const int _jsonVersionDeprecatedObject = 0;
const int _jsonVersionString = 1;
const int _jsonVersionObject = 3;

class JSONColumn extends Column<Object?> {
  @override
  final String name;
  final String _typeName;
  final ServerContext _sc;

  // Parsed from type string (for typed paths declared via `JSON(path Type)`).
  final List<String> _typedPaths = [];
  final List<Column<Object?>> _typedColumns = [];

  // Resolved dynamically during decode.
  final List<String> _dynamicPaths = [];
  final List<DynamicColumn> _dynamicColumns = [];

  // String-mode storage.
  final List<String> _stringRows = [];

  // Object-mode row count (typed/dynamic columns share row count).
  int _rows = 0;

  int _version = _jsonVersionString;

  JSONColumn(this.name, this._typeName,
      [ServerContext sc = defaultServerContext])
      : _sc = sc {
    // Parse JSON(path Type, ...) declarations.
    if (_typeName.startsWith('JSON(') && _typeName.endsWith(')')) {
      final inner = _typeName.substring('JSON('.length, _typeName.length - 1);
      final parts = _splitJsonTypeParts(inner);
      for (final raw in parts) {
        final p = raw.trim();
        if (p.startsWith('max_dynamic_paths=') ||
            p.startsWith('max_dynamic_types=')) {
          continue;
        }
        if (p.startsWith('SKIP REGEXP') || p.startsWith('SKIP')) {
          continue;
        }
        // path Type — path may be backtick-quoted.
        final spaceIdx = p.indexOf(' ');
        if (spaceIdx <= 0) continue;
        var path = p.substring(0, spaceIdx).trim();
        if (path.length >= 2 && path.startsWith('`') && path.endsWith('`')) {
          path = path.substring(1, path.length - 1);
        }
        final t = p.substring(spaceIdx + 1).trim();
        _typedPaths.add(path);
        _typedColumns.add(columnFromType(t, path, _sc));
      }
    }
  }

  @override
  String get type => _typeName;

  @override
  int get rowCount =>
      _version == _jsonVersionString ? _stringRows.length : _rows;

  @override
  Future<void> readStatePrefix(ClickHouseReader reader) async {
    final bytes = await reader.readBytes(8);
    final bd = ByteData.sublistView(bytes);
    _version = bd.getUint64(0, Endian.little);
    switch (_version) {
      case _jsonVersionString:
        return;
      case _jsonVersionObject:
        await _decodeObjectHeaderV3(reader);
        return;
      case _jsonVersionDeprecatedObject:
        await _decodeObjectHeaderV1(reader);
        return;
      default:
        throw UnsupportedError(
            'clickhouse: unsupported JSON serialization version $_version');
    }
  }

  Future<void> _decodeObjectHeaderV3(ClickHouseReader reader) async {
    final total = await reader.readUVarInt();
    for (int i = 0; i < total; i++) {
      _dynamicPaths.add(await reader.readString());
    }
    // Typed sub-column prefixes (only if column needs one; no-op for primitives).
    for (final col in _typedColumns) {
      await col.readStatePrefix(reader);
    }
    // Dynamic sub-column prefixes — one per dynamic path.
    for (int i = 0; i < total; i++) {
      final dyn = DynamicColumn(_dynamicPaths[i], 'Dynamic', _sc);
      await dyn.readStatePrefix(reader);
      _dynamicColumns.add(dyn);
    }
  }

  Future<void> _decodeObjectHeaderV1(ClickHouseReader reader) async {
    await reader.readUVarInt(); // maxDynamicPaths
    final total = await reader.readUVarInt();
    for (int i = 0; i < total; i++) {
      _dynamicPaths.add(await reader.readString());
    }
    for (final col in _typedColumns) {
      await col.readStatePrefix(reader);
    }
    for (int i = 0; i < total; i++) {
      final dyn = DynamicColumn(_dynamicPaths[i], 'Dynamic', _sc);
      await dyn.readStatePrefix(reader);
      _dynamicColumns.add(dyn);
    }
  }

  @override
  void writeStatePrefix(ClickHouseBuffer buffer) {
    // String-mode write only for now (smallest wire format).
    final bd = ByteData(8);
    bd.setUint64(0, _jsonVersionString, Endian.little);
    buffer.writeRaw(bd.buffer.asUint8List());
    _version = _jsonVersionString;
  }

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    _rows = rows;
    switch (_version) {
      case _jsonVersionString:
        for (int i = 0; i < rows; i++) {
          _stringRows.add(await reader.readString());
        }
        return;
      case _jsonVersionObject:
      case _jsonVersionDeprecatedObject:
        for (final col in _typedColumns) {
          await col.decode(reader, rows);
        }
        for (final col in _dynamicColumns) {
          await col.decode(reader, rows);
        }
        if (_version == _jsonVersionDeprecatedObject) {
          // SharedData per row — one UInt64 each, drained.
          await reader.readBytes(8 * rows);
        }
        return;
      default:
        throw UnsupportedError(
            'clickhouse: cannot decode JSON serialization version $_version');
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    // String-mode encode for now.
    for (final v in _stringRows) {
      buffer.writeString(v);
    }
  }

  @override
  Object? valueAt(int i) {
    switch (_version) {
      case _jsonVersionString:
        return _stringRows[i];
      case _jsonVersionObject:
      case _jsonVersionDeprecatedObject:
        final result = <String, Object?>{};
        for (int j = 0; j < _typedPaths.length; j++) {
          result[_typedPaths[j]] = _typedColumns[j].valueAt(i);
        }
        for (int j = 0; j < _dynamicPaths.length; j++) {
          result[_dynamicPaths[j]] = _dynamicColumns[j].valueAt(i);
        }
        return result;
      default:
        return null;
    }
  }

  @override
  void reset() {
    _stringRows.clear();
    _rows = 0;
    for (final c in _typedColumns) {
      c.reset();
    }
    for (final c in _dynamicColumns) {
      c.reset();
    }
    _dynamicPaths.clear();
    _dynamicColumns.clear();
  }

  @override
  void addValue(Object? value) {
    // String-mode write: serialize to string.
    if (value == null) {
      _stringRows.add('null');
    } else if (value is String) {
      _stringRows.add(value);
    } else {
      _stringRows.add(value.toString());
    }
  }
}

// Split a JSON(...) type body at top-level commas, ignoring nested parens
// and backtick-quoted identifiers.
List<String> _splitJsonTypeParts(String s) {
  final out = <String>[];
  final buf = StringBuffer();
  int depth = 0;
  bool inBackticks = false;
  for (int i = 0; i < s.length; i++) {
    final ch = s[i];
    if (ch == '`') inBackticks = !inBackticks;
    if (ch == '(' && !inBackticks) depth++;
    if (ch == ')' && !inBackticks) depth--;
    if (ch == ',' && depth == 0 && !inBackticks) {
      out.add(buf.toString());
      buf.clear();
      continue;
    }
    buf.write(ch);
  }
  if (buf.isNotEmpty) out.add(buf.toString());
  return out;
}
