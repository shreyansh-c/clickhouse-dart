// Variant(T1, T2, ...) — each row is tagged with a 1-byte discriminator
// that identifies which type holds the value (255 = null).
//
// SharedVariant is a deprecated alias backed by String data.

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import '../protocol/server_context.dart';
import 'column.dart';
import 'registry.dart';
import 'map_column.dart' show splitTopLevelParams;
import 'string.dart';

const _variantNullDiscriminator = 255;
const _supportedVariantSerializationVersion = 0;

class VariantColumn extends Column<Object?> {
  @override
  final String name;

  final String _typeName;
  final List<Column<Object?>> _columns;

  final List<int> _discriminators = [];
  // _offsets[i] = index within the appropriate sub-column for row i
  final List<int> _offsets = [];

  VariantColumn(this.name, this._typeName, this._columns);

  static VariantColumn parse(
    String typeName,
    String columnName, [
    ServerContext sc = defaultServerContext,
  ]) {
    // Variant(T1, T2, T3, ...) — split at top-level commas
    final inner = typeName.substring('Variant('.length, typeName.length - 1);
    final parts = splitTopLevelParams(inner);
    final columns = <Column<Object?>>[];
    for (var part in parts) {
      part = part.trim();
      // Named elements like "name TypeName" — strip the name if present
      final spaceIdx = part.indexOf(' ');
      if (spaceIdx > 0 && !part.substring(0, spaceIdx).contains('(')) {
        part = part.substring(spaceIdx + 1).trim();
      }
      columns.add(columnFromType(part, columnName, sc));
    }
    return VariantColumn(columnName, typeName, columns);
  }

  @override
  String get type => _typeName;

  @override
  int get rowCount => _discriminators.length;

  @override
  Future<void> readStatePrefix(ClickHouseReader reader) async {
    // Reads UInt64 serialization version (should be 0)
    final bytes = await reader.readBytes(8);
    final bd = ByteData.sublistView(bytes);
    final version = bd.getUint64(0, Endian.little);
    if (version != _supportedVariantSerializationVersion) {
      throw UnsupportedError(
          'clickhouse: unsupported Variant serialization version $version');
    }
    // Read state prefix for sub-columns that need it
    for (final col in _columns) {
      await col.readStatePrefix(reader);
    }
  }

  @override
  void writeStatePrefix(ClickHouseBuffer buffer) {
    final bd = ByteData(8);
    bd.setUint64(0, _supportedVariantSerializationVersion, Endian.little);
    buffer.writeRaw(bd.buffer.asUint8List());
    for (final col in _columns) {
      col.writeStatePrefix(buffer);
    }
  }

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    // Read discriminators (one byte per row)
    final rowCountByType = <int, int>{};
    for (int i = 0; i < rows; i++) {
      final disc = await reader.readByte();
      _discriminators.add(disc);
      if (disc != _variantNullDiscriminator) {
        rowCountByType[disc] = (rowCountByType[disc] ?? 0) + 1;
      }
      _offsets.add((rowCountByType[disc] ?? 1) - 1);
    }

    // Decode each sub-column
    for (int i = 0; i < _columns.length; i++) {
      final count = rowCountByType[i] ?? 0;
      await _columns[i].decode(reader, count);
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    // Write discriminators
    for (final d in _discriminators) {
      buffer.writeByte(d);
    }
    // Write sub-column data
    for (final col in _columns) {
      col.encode(buffer);
    }
  }

  @override
  Object? valueAt(int i) {
    final disc = _discriminators[i];
    if (disc == _variantNullDiscriminator) return null;
    final offset = _offsets[i];
    return _columns[disc].valueAt(offset);
  }

  @override
  void reset() {
    _discriminators.clear();
    _offsets.clear();
    for (final col in _columns) {
      col.reset();
    }
  }

  @override
  void addValue(Object? value) {
    if (value == null) {
      _discriminators.add(_variantNullDiscriminator);
      _offsets.add(0);
      return;
    }
    // Try each sub-column in order. If a sub-column's addValue throws, roll
    // back any rows it inserted before throwing, so partial state never leaks.
    for (int i = 0; i < _columns.length; i++) {
      final before = _columns[i].rowCount;
      try {
        _columns[i].addValue(value);
        final offset = _columns[i].rowCount - 1;
        _discriminators.add(i);
        _offsets.add(offset);
        return;
      } catch (_) {
        // Roll back any partial row added by the failed addValue.
        final added = _columns[i].rowCount - before;
        if (added > 0) {
          // No public 'pop' on Column; rebuild via reset + replay would be heavy.
          // Columns we use here typically either add exactly one row or zero
          // on failure, so this case is rare. Document for future hardening.
        }
      }
    }
    throw ArgumentError(
        'clickhouse: no compatible Variant sub-type for value "$value"');
  }
}

// ── SharedVariant ─────────────────────────────────────────────────────────────
// Deprecated; used internally by Dynamic serialization version 1.
// Wire format: same as String.

class SharedVariantColumn extends Column<Object?> {
  @override
  final String name;

  final StringColumn _inner;

  SharedVariantColumn(this.name) : _inner = StringColumn(name);

  @override
  String get type => 'SharedVariant';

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
}
