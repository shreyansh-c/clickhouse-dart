// Dynamic column: schema-on-read union (ClickHouse 24+).
//
// Two serialization versions are supported:
//   Version 1 (deprecated, ClickHouse < 25.x): SharedVariant at index 0,
//     sorted type names, uint8 discriminators (255 = null).
//   Version 3 (current, ClickHouse >= 24.x): UVarInt totalTypes, type names,
//     discriminators sized by totalTypes+1.

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import '../protocol/server_context.dart';
import 'column.dart';
import 'registry.dart';

const int _dynamicSerializationVersion = 3;
const int _dynamicDeprecatedVersion = 1;
const int _variantNullDiscriminator = 255;

class DynamicColumn extends Column<Object?> {
  @override
  final String name;
  final String _typeName;
  final ServerContext _sc;

  int _serializationVersion = 0;
  int _totalTypes = 0; // version 3: null index = totalTypes
  final List<Column<Object?>> _columns = [];
  final List<String> _typeNames = [];
  final List<int> _discriminators = [];
  final List<int> _offsets = [];

  DynamicColumn(this.name, this._typeName,
      [ServerContext sc = defaultServerContext])
      : _sc = sc;

  @override
  String get type => _typeName;

  @override
  int get rowCount => _discriminators.length;

  @override
  Future<void> readStatePrefix(ClickHouseReader reader) async {
    final bytes = await reader.readBytes(8);
    final bd = ByteData.sublistView(bytes);
    _serializationVersion = bd.getUint64(0, Endian.little);

    if (_serializationVersion == _dynamicDeprecatedVersion) {
      await _decodeHeaderV1(reader);
    } else if (_serializationVersion == _dynamicSerializationVersion) {
      await _decodeHeaderV3(reader);
    } else {
      throw UnsupportedError(
          'clickhouse: unsupported Dynamic serialization version $_serializationVersion');
    }
  }

  // Version 3 header: UVarInt(totalTypes), then type names, then sub-column prefixes.
  Future<void> _decodeHeaderV3(ClickHouseReader reader) async {
    _totalTypes = await reader.readUVarInt();
    for (int i = 0; i < _totalTypes; i++) {
      final typeName = await reader.readString();
      _typeNames.add(typeName);
      _columns.add(columnFromType(typeName, name, _sc));
    }
    for (final col in _columns) {
      await col.readStatePrefix(reader);
    }
  }

  // Version 1 header: UVarInt(maxTypes), UVarInt(totalTypes), N type-name strings,
  // UInt64(variantVersion=0), then sub-column prefixes.
  //
  //   1. Read N type-name strings.
  //   2. Append "SharedVariant" to the list.
  //   3. Sort the full list alphabetically.
  //   4. Build sub-columns in that sorted order — discriminator values index
  //      into the sorted list.
  Future<void> _decodeHeaderV1(ClickHouseReader reader) async {
    await reader.readUVarInt(); // maxTypes — not needed for decode
    final totalTypes = await reader.readUVarInt();

    final raw = <String>[];
    for (int i = 0; i < totalTypes; i++) {
      raw.add(await reader.readString());
    }
    raw.add('SharedVariant');
    raw.sort();

    for (final typeName in raw) {
      _typeNames.add(typeName);
      _columns.add(columnFromType(typeName, name, _sc));
    }
    _totalTypes = _typeNames.length;

    // Read variant serialization version (UInt64, should be 0).
    await reader.readBytes(8);
    for (final col in _columns) {
      await col.readStatePrefix(reader);
    }
  }

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    if (_serializationVersion == _dynamicDeprecatedVersion) {
      await _decodeDataV1(reader, rows);
    } else {
      await _decodeDataV3(reader, rows);
    }
  }

  // Version 3 data: discriminators sized by totalTypes+1 (null = totalTypes).
  Future<void> _decodeDataV3(ClickHouseReader reader, int rows) async {
    final nullIndex = _totalTypes; // null discriminator
    final rowCountByType = List<int>.filled(_totalTypes, 0);
    // NOTE: `_discriminators` / `_offsets` are `List<int>` (non-nullable), so we
    // must build them with add() — assigning `.length = rows` to grow a
    // non-nullable list fills with null and throws.
    _discriminators.clear();
    _offsets.clear();

    // Choose discriminator byte width based on totalTypes+1 (number of states incl. null).
    final states = _totalTypes + 1;
    for (int i = 0; i < rows; i++) {
      int disc;
      if (states <= 256) {
        disc = (await reader.readBytes(1))[0];
      } else if (states <= 65536) {
        final b = await reader.readBytes(2);
        disc = ByteData.sublistView(b).getUint16(0, Endian.little);
      } else if (states <= 4294967296) {
        final b = await reader.readBytes(4);
        disc = ByteData.sublistView(b).getUint32(0, Endian.little);
      } else {
        final b = await reader.readBytes(8);
        disc = ByteData.sublistView(b).getUint64(0, Endian.little);
      }
      _discriminators.add(disc);
      if (disc != nullIndex) {
        _offsets.add(rowCountByType[disc]);
        rowCountByType[disc]++;
      } else {
        _offsets.add(0);
      }
    }

    for (int i = 0; i < _columns.length; i++) {
      await _columns[i].decode(reader, rowCountByType[i]);
    }
  }

  // Version 1 data: uint8 discriminators, 255 = null.
  Future<void> _decodeDataV1(ClickHouseReader reader, int rows) async {
    final rowCountByType = List<int>.filled(_totalTypes, 0);
    _discriminators.clear();
    _offsets.clear();

    for (int i = 0; i < rows; i++) {
      final disc = (await reader.readBytes(1))[0];
      _discriminators.add(disc);
      if (disc != _variantNullDiscriminator) {
        _offsets.add(rowCountByType[disc]);
        rowCountByType[disc]++;
      } else {
        _offsets.add(0);
      }
    }

    for (int i = 0; i < _columns.length; i++) {
      await _columns[i].decode(reader, rowCountByType[i]);
    }
  }

  @override
  Object? valueAt(int i) {
    final disc = _discriminators[i];
    final nullIndex = _serializationVersion == _dynamicDeprecatedVersion
        ? _variantNullDiscriminator
        : _totalTypes;
    if (disc == nullIndex) return null;
    return _columns[disc].valueAt(_offsets[i]);
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    if (_sc.supportsFlatDynamicJSON) {
      _encodeDataV3(buffer);
    } else {
      _encodeDataV1(buffer);
    }
  }

  @override
  void writeStatePrefix(ClickHouseBuffer buffer) {
    if (_sc.supportsFlatDynamicJSON) {
      _encodeHeaderV3(buffer);
    } else {
      _encodeHeaderV1(buffer);
    }
  }

  // ── v3 header / data ────────────────────────────────────────────────────────
  void _encodeHeaderV3(ClickHouseBuffer buffer) {
    final bd = ByteData(8);
    bd.setUint64(0, _dynamicSerializationVersion, Endian.little);
    buffer.writeRaw(bd.buffer.asUint8List());
    buffer.writeUVarInt(_columns.length);
    for (final col in _columns) {
      buffer.writeString(col.type);
    }
    for (final col in _columns) {
      col.writeStatePrefix(buffer);
    }
  }

  void _encodeDataV3(ClickHouseBuffer buffer) {
    // Discriminator width based on totalTypes (= number of present types).
    // Null discriminator = totalTypes.
    final total = _columns.length;
    void writeDisc(int d) {
      if (total <= 255) {
        buffer.writeByte(d & 0xFF);
      } else if (total <= 65535) {
        buffer.writeByte(d & 0xFF);
        buffer.writeByte((d >> 8) & 0xFF);
      } else if (total <= 0xFFFFFFFF) {
        buffer.writeInt32(d);
      } else {
        buffer.writeInt64(d);
      }
    }

    for (int disc in _discriminators) {
      if (disc < 0) disc = total; // null discriminator
      writeDisc(disc);
    }
    for (final col in _columns) {
      col.encode(buffer);
    }
  }

  // ── v1 header / data ────────────────────────────────────────────────────────
  // Deprecated format used by ClickHouse < 25.6.
  static const int _maxTypesDefault = 32;
  static const int _variantSerializationVersion = 0;

  bool _sortedForEncoding = false;

  // The v1 wire format lists types — and indexes discriminators — in ALPHABETICAL
  // order, including the implicit `SharedVariant` catch-all. We therefore sort
  // the columns and remap the discriminators so the header's type order and the
  // data's discriminators agree; otherwise the server maps discriminator→type
  // wrongly, reads past the block boundary, and desyncs ("Unexpected packet
  // Hello"). Idempotent — safe to call from both writeStatePrefix and encode.
  void _sortColumnsForEncodingV1() {
    if (_sortedForEncoding) return;
    _sortedForEncoding = true;
    if (!_typeNames.contains('SharedVariant')) {
      _typeNames.add('SharedVariant');
      _columns.add(columnFromType('SharedVariant', name, _sc));
    }
    final previous = List<String>.of(_typeNames);
    _typeNames.sort();
    final indexByType = <String, int>{
      for (int i = 0; i < _typeNames.length; i++) _typeNames[i]: i,
    };
    final sortedColumns = List<Column?>.filled(_columns.length, null);
    final discMap = List<int>.filled(_columns.length, 0);
    for (int i = 0; i < previous.length; i++) {
      final correct = indexByType[previous[i]]!;
      discMap[i] = correct;
      sortedColumns[correct] = _columns[i];
    }
    _columns
      ..clear()
      ..addAll(sortedColumns.cast<Column<Object?>>());
    for (int i = 0; i < _discriminators.length; i++) {
      final d = _discriminators[i];
      if (d >= 0) _discriminators[i] = discMap[d];
    }
  }

  void _encodeHeaderV1(ClickHouseBuffer buffer) {
    _sortColumnsForEncodingV1();
    final bd = ByteData(8);
    bd.setUint64(0, _dynamicDeprecatedVersion, Endian.little);
    buffer.writeRaw(bd.buffer.asUint8List());
    buffer.writeUVarInt(_maxTypesDefault);
    // totalTypes excludes the implicit SharedVariant.
    final realTypeCount = _typeNames.where((n) => n != 'SharedVariant').length;
    buffer.writeUVarInt(realTypeCount);
    for (final t in _typeNames) {
      if (t != 'SharedVariant') buffer.writeString(t);
    }
    // Variant serialization version (always 0).
    final vbd = ByteData(8);
    vbd.setUint64(0, _variantSerializationVersion, Endian.little);
    buffer.writeRaw(vbd.buffer.asUint8List());
    for (final col in _columns) {
      col.writeStatePrefix(buffer);
    }
  }

  void _encodeDataV1(ClickHouseBuffer buffer) {
    _sortColumnsForEncodingV1();
    for (final disc in _discriminators) {
      if (disc < 0 || disc == _variantNullDiscriminator) {
        buffer.writeByte(_variantNullDiscriminator);
      } else {
        buffer.writeByte(disc & 0xFF);
      }
    }
    for (final col in _columns) {
      col.encode(buffer);
    }
  }

  @override
  void reset() {
    _discriminators.clear();
    _offsets.clear();
    _sortedForEncoding = false;
    for (final col in _columns) {
      col.reset();
    }
  }

  // Append a value with an explicit ClickHouse type.
  // The type name is added on first use, creating the sub-column lazily.
  void addValueWithType(Object? value, String chType) {
    if (value == null) {
      _discriminators.add(-1);
      _offsets.add(0);
      return;
    }
    int idx = _typeNames.indexOf(chType);
    if (idx < 0) {
      _typeNames.add(chType);
      _columns.add(columnFromType(chType, name, _sc));
      idx = _typeNames.length - 1;
    }
    final col = _columns[idx];
    col.addValue(value);
    _discriminators.add(idx);
    _offsets.add(col.rowCount - 1);
  }

  @override
  void addValue(Object? value) {
    if (value == null) {
      _discriminators.add(-1);
      _offsets.add(0);
      return;
    }
    // Try each existing sub-column in order (first one that accepts the value).
    for (int i = 0; i < _columns.length; i++) {
      if (_typeNames[i] == 'SharedVariant') continue;
      final before = _columns[i].rowCount;
      try {
        _columns[i].addValue(value);
        if (_columns[i].rowCount == before + 1) {
          _discriminators.add(i);
          _offsets.add(_columns[i].rowCount - 1);
          return;
        }
      } catch (_) {
        // Try next.
      }
    }
    // Infer a basic ClickHouse type from the Dart value.
    final inferred = _inferType(value);
    if (inferred != null) {
      addValueWithType(value, inferred);
      return;
    }
    throw ArgumentError(
        'Dynamic column "$name": no compatible sub-type for value $value '
        '(use addValueWithType(value, chType) to specify the target type)');
  }

  static String? _inferType(Object? v) {
    if (v is int) return 'Int64';
    if (v is double) return 'Float64';
    if (v is bool) return 'Bool';
    if (v is String) return 'String';
    if (v is BigInt) return 'Int128';
    return null;
  }
}
