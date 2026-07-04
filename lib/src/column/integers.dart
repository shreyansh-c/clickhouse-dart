// UInt128/256, Int128/256.
// Fixed-width integers: flat little-endian arrays. 128/256-bit types use BigInt.

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

// ── UInt8 ──────────────────────────────────────────────────────────────────

class UInt8Column extends Column<int> {
  @override
  final String name;
  final List<int> _data = [];

  UInt8Column(this.name);

  @override
  String get type => 'UInt8';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows);
    _data.addAll(bytes);
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final v in _data) {
      buffer.writeByte(v);
    }
  }

  @override
  int valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add(((value as int?) ?? 0) & 0xFF);
}

// ── UInt16 ─────────────────────────────────────────────────────────────────

class UInt16Column extends Column<int> {
  @override
  final String name;
  final List<int> _data = [];

  UInt16Column(this.name);

  @override
  String get type => 'UInt16';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 2);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _data.add(bd.getUint16(i * 2, Endian.little));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final v in _data) {
      buffer.writeByte(v & 0xFF);
      buffer.writeByte((v >> 8) & 0xFF);
    }
  }

  @override
  int valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add(((value as int?) ?? 0) & 0xFFFF);
}

// ── UInt32 ─────────────────────────────────────────────────────────────────

class UInt32Column extends Column<int> {
  @override
  final String name;
  final List<int> _data = [];

  UInt32Column(this.name);

  @override
  String get type => 'UInt32';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 4);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _data.add(bd.getUint32(i * 4, Endian.little));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final v in _data) {
      buffer.writeInt32(v);
    }
  }

  @override
  int valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add((value as int?) ?? 0);
}

// ── UInt64 ─────────────────────────────────────────────────────────────────

class UInt64Column extends Column<int> {
  @override
  final String name;
  final List<int> _data = [];

  UInt64Column(this.name);

  @override
  String get type => 'UInt64';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 8);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _data.add(bd.getUint64(i * 8, Endian.little));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final v in _data) {
      buffer.writeInt64(v);
    }
  }

  @override
  int valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add((value as int?) ?? 0);
}

// ── Int8 ───────────────────────────────────────────────────────────────────

class Int8Column extends Column<int> {
  @override
  final String name;
  final List<int> _data = [];

  Int8Column(this.name);

  @override
  String get type => 'Int8';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _data.add(bd.getInt8(i));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final v in _data) {
      buffer.writeByte(v & 0xFF);
    }
  }

  @override
  int valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add((value as int?) ?? 0);
}

// ── Int16 ──────────────────────────────────────────────────────────────────

class Int16Column extends Column<int> {
  @override
  final String name;
  final List<int> _data = [];

  Int16Column(this.name);

  @override
  String get type => 'Int16';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 2);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _data.add(bd.getInt16(i * 2, Endian.little));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final v in _data) {
      buffer.writeByte(v & 0xFF);
      buffer.writeByte((v >> 8) & 0xFF);
    }
  }

  @override
  int valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add((value as int?) ?? 0);
}

// ── Int32 ──────────────────────────────────────────────────────────────────

class Int32Column extends Column<int> {
  @override
  final String name;
  final List<int> _data = [];

  Int32Column(this.name);

  @override
  String get type => 'Int32';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 4);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _data.add(bd.getInt32(i * 4, Endian.little));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final v in _data) {
      buffer.writeInt32(v);
    }
  }

  @override
  int valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add((value as int?) ?? 0);
}

// ── Int64 ──────────────────────────────────────────────────────────────────

class Int64Column extends Column<int> {
  @override
  final String name;
  final List<int> _data = [];

  Int64Column(this.name);

  @override
  String get type => 'Int64';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 8);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _data.add(bd.getInt64(i * 8, Endian.little));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final v in _data) {
      buffer.writeInt64(v);
    }
  }

  @override
  int valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add((value as int?) ?? 0);
}

// ── BigInt helpers (used by 128/256-bit columns) ───────────────────────────

BigInt _uint64ToBigInt(int v) {
  if (v >= 0) return BigInt.from(v);
  return BigInt.from(v) + (BigInt.one << 64);
}

void _writeBigIntLE(ClickHouseBuffer buffer, BigInt value, int byteSize) {
  var v = value;
  if (v < BigInt.zero) {
    v = v + (BigInt.one << (byteSize * 8));
  }
  for (int i = 0; i < byteSize; i++) {
    buffer.writeByte((v & BigInt.from(0xFF)).toInt());
    v >>= 8;
  }
}

// ── UInt128 ────────────────────────────────────────────────────────────────

class UInt128Column extends Column<BigInt> {
  @override
  final String name;
  final List<BigInt> _data = [];

  UInt128Column(this.name);

  @override
  String get type => 'UInt128';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 16);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      final lo = bd.getUint64(i * 16, Endian.little);
      final hi = bd.getUint64(i * 16 + 8, Endian.little);
      _data.add((_uint64ToBigInt(hi) << 64) | _uint64ToBigInt(lo));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final v in _data) {
      _writeBigIntLE(buffer, v, 16);
    }
  }

  @override
  BigInt valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add((value as BigInt?) ?? BigInt.zero);
}

// ── Int128 ─────────────────────────────────────────────────────────────────

class Int128Column extends Column<BigInt> {
  @override
  final String name;
  final List<BigInt> _data = [];

  Int128Column(this.name);

  @override
  String get type => 'Int128';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 16);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      final lo = bd.getUint64(i * 16, Endian.little);
      final hi = bd.getInt64(i * 16 + 8, Endian.little);
      _data.add((BigInt.from(hi) << 64) | _uint64ToBigInt(lo));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final v in _data) {
      _writeBigIntLE(buffer, v, 16);
    }
  }

  @override
  BigInt valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add((value as BigInt?) ?? BigInt.zero);
}

// ── UInt256 ────────────────────────────────────────────────────────────────

class UInt256Column extends Column<BigInt> {
  @override
  final String name;
  final List<BigInt> _data = [];

  UInt256Column(this.name);

  @override
  String get type => 'UInt256';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 32);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      final base = i * 32;
      final w0 = bd.getUint64(base, Endian.little);
      final w1 = bd.getUint64(base + 8, Endian.little);
      final w2 = bd.getUint64(base + 16, Endian.little);
      final w3 = bd.getUint64(base + 24, Endian.little);
      _data.add((_uint64ToBigInt(w3) << 192) |
          (_uint64ToBigInt(w2) << 128) |
          (_uint64ToBigInt(w1) << 64) |
          _uint64ToBigInt(w0));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final v in _data) {
      _writeBigIntLE(buffer, v, 32);
    }
  }

  @override
  BigInt valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add((value as BigInt?) ?? BigInt.zero);
}

// ── Int256 ─────────────────────────────────────────────────────────────────

class Int256Column extends Column<BigInt> {
  @override
  final String name;
  final List<BigInt> _data = [];

  Int256Column(this.name);

  @override
  String get type => 'Int256';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 32);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      final base = i * 32;
      final w0 = bd.getUint64(base, Endian.little);
      final w1 = bd.getUint64(base + 8, Endian.little);
      final w2 = bd.getUint64(base + 16, Endian.little);
      final w3 = bd.getInt64(base + 24, Endian.little);
      _data.add((BigInt.from(w3) << 192) |
          (_uint64ToBigInt(w2) << 128) |
          (_uint64ToBigInt(w1) << 64) |
          _uint64ToBigInt(w0));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final v in _data) {
      _writeBigIntLE(buffer, v, 32);
    }
  }

  @override
  BigInt valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add((value as BigInt?) ?? BigInt.zero);
}
