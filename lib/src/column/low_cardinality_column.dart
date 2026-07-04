// LowCardinality(T) — dictionary-encoded column.
// State prefix: UInt64(1). Per block: UInt64(serType), Int64(dictRows), dict, Int64(keyRows), keys.

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

const _sharedDictionariesWithAdditionalKeys = 1;
const _needGlobalDictionaryBit = 1 << 8;
const _hasAdditionalKeysBit = 1 << 9;
const _needUpdateDictionary = 1 << 10;
const _updateAll = _hasAdditionalKeysBit | _needUpdateDictionary;

const _keyUInt8 = 0;
const _keyUInt16 = 1;
const _keyUInt32 = 2;
const _keyUInt64 = 3;

class LowCardinalityColumn extends Column<Object?> {
  @override
  final String name;

  final String _typeName;
  final Column<Object?> _inner; // dict storage — base type, NOT wrapped in Nullable
  final bool _nullable; // true when original inner type was Nullable(...)

  // Decode path state
  final List<int> _decodedKeys = [];

  // Encode path state
  bool _dictInit = false;
  final Map<Object, int> _dictMap = {};
  final List<int> _pendingKeys = [];

  LowCardinalityColumn(this.name, this._typeName, this._inner, this._nullable);

  @override
  String get type => _typeName;

  @override
  int get rowCount =>
      _decodedKeys.isNotEmpty ? _decodedKeys.length : _pendingKeys.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    if (rows == 0) return;

    final serType = await reader.readUInt64();
    final keyType = serType & 0xFF;

    // Validate the serialization flag bits.
    if ((serType & _needGlobalDictionaryBit) != 0) {
      throw Exception(
          'LowCardinality "$name": global dictionary is not supported');
    }
    if ((serType & _hasAdditionalKeysBit) == 0) {
      throw Exception(
          'LowCardinality "$name": additional-keys bit is missing in serType byte');
    }
    if (keyType < _keyUInt8 || keyType > _keyUInt64) {
      throw Exception(
          'LowCardinality "$name": invalid index serialization key type $keyType');
    }

    final dictRows = await reader.readInt64();
    await _inner.decode(reader, dictRows);

    final keyRows = await reader.readInt64();
    for (int i = 0; i < keyRows; i++) {
      switch (keyType) {
        case _keyUInt8:
          _decodedKeys.add(await reader.readByte());
        case _keyUInt16:
          final b = await reader.readBytes(2);
          _decodedKeys.add(ByteData.sublistView(b).getUint16(0, Endian.little));
        case _keyUInt32:
          final b = await reader.readBytes(4);
          _decodedKeys.add(ByteData.sublistView(b).getUint32(0, Endian.little));
        default:
          _decodedKeys.add(await reader.readUInt64());
      }
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    if (_pendingKeys.isEmpty) return;

    final dictSize = _inner.rowCount;
    final int keyType;
    if (dictSize <= 256) {
      keyType = _keyUInt8;
    } else if (dictSize <= 65536) {
      keyType = _keyUInt16;
    } else if (dictSize <= 4294967296) {
      keyType = _keyUInt32;
    } else {
      keyType = _keyUInt64;
    }

    buffer.writeInt64(_updateAll | keyType);
    buffer.writeInt64(dictSize);
    _inner.encode(buffer);
    buffer.writeInt64(_pendingKeys.length);

    for (final k in _pendingKeys) {
      switch (keyType) {
        case _keyUInt8:
          buffer.writeByte(k & 0xFF);
        case _keyUInt16:
          buffer.writeByte(k & 0xFF);
          buffer.writeByte((k >> 8) & 0xFF);
        case _keyUInt32:
          buffer.writeInt32(k);
        default:
          buffer.writeInt64(k);
      }
    }
  }

  @override
  Object? valueAt(int i) {
    final keyIdx = _decodedKeys[i];
    if (_nullable && keyIdx == 0) return null;
    return _inner.valueAt(keyIdx);
  }

  @override
  void reset() {
    _inner.reset();
    _decodedKeys.clear();
    _dictMap.clear();
    _pendingKeys.clear();
    _dictInit = false;
  }

  @override
  void addValue(Object? value) {
    if (!_dictInit) {
      _dictInit = true;
      _inner.addValue(null); // null sentinel at index 0
    }
    if (value == null) {
      _pendingKeys.add(0);
      return;
    }
    final key = value; // promoted to non-null Object by the null guard above
    if (!_dictMap.containsKey(key)) {
      _dictMap[key] = _inner.rowCount;
      _inner.addValue(value);
    }
    _pendingKeys.add(_dictMap[key]!);
  }

  @override
  Future<void> readStatePrefix(ClickHouseReader reader) async {
    final version = await reader.readUInt64();
    if (version != _sharedDictionariesWithAdditionalKeys) {
      throw Exception(
          'LowCardinality: unexpected state version $version, '
          'expected $_sharedDictionariesWithAdditionalKeys');
    }
  }

  @override
  void writeStatePrefix(ClickHouseBuffer buffer) {
    buffer.writeInt64(_sharedDictionariesWithAdditionalKeys);
  }
}
