// Binary write buffer — every protocol primitive goes through here.

import 'dart:convert';
import 'dart:typed_data';

class ClickHouseBuffer {
  final _buf = <int>[];

  Uint8List get bytes => Uint8List.fromList(_buf);
  int get length => _buf.length;

  void reset() => _buf.clear();

  // PutByte
  void writeByte(int v) => _buf.add(v & 0xFF);

  // PutBool — 1 byte, 0 or 1
  void writeBool(bool v) => _buf.add(v ? 1 : 0);

  // writeUVarInt — unsigned LEB128 varint.
  void writeUVarInt(int value) {
    while (value >= 0x80) {
      _buf.add((value & 0x7F) | 0x80);
      value = value >> 7;
    }
    _buf.add(value & 0x7F);
  }

  // PutString — UVarInt(len) + UTF-8 bytes
  void writeString(String s) {
    final encoded = utf8.encode(s);
    writeUVarInt(encoded.length);
    _buf.addAll(encoded);
  }

  // PutInt32 — 4 bytes little-endian
  void writeInt32(int v) {
    _buf.add(v & 0xFF);
    _buf.add((v >> 8) & 0xFF);
    _buf.add((v >> 16) & 0xFF);
    _buf.add((v >> 24) & 0xFF);
  }

  // PutInt64 — 8 bytes little-endian
  void writeInt64(int v) {
    for (int i = 0; i < 8; i++) {
      _buf.add((v >> (i * 8)) & 0xFF);
    }
  }

  // PutFloat32 — 4 bytes little-endian IEEE-754
  void writeFloat32(double v) {
    final bd = ByteData(4)..setFloat32(0, v, Endian.little);
    for (int i = 0; i < 4; i++) {
      _buf.add(bd.getUint8(i));
    }
  }

  // PutFloat64 — 8 bytes little-endian IEEE-754
  void writeFloat64(double v) {
    final bd = ByteData(8)..setFloat64(0, v, Endian.little);
    for (int i = 0; i < 8; i++) {
      _buf.add(bd.getUint8(i));
    }
  }

  // PutRaw — copy raw bytes with no length prefix
  void writeRaw(List<int> data) => _buf.addAll(data);
}
