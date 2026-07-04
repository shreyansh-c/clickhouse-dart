// BFloat16 (brain float) — 2-byte float with the same 8-bit exponent as
// Float32 but only a 7-bit mantissa. Wire layout is exactly the upper 16
// bits of the equivalent Float32 IEEE-754 representation, written
// little-endian. ClickHouse 24.11+.

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

class BFloat16Column extends Column<double> {
  @override
  final String name;
  final List<double> _data = [];

  BFloat16Column(this.name);

  @override
  String get type => 'BFloat16';

  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 2);
    final bd = ByteData.sublistView(bytes);
    final tmp = ByteData(4);
    for (int i = 0; i < rows; i++) {
      // Pack [0,0, lo, hi] in little-endian — equivalent to BF16 << 16.
      tmp.setUint8(0, 0);
      tmp.setUint8(1, 0);
      tmp.setUint8(2, bd.getUint8(i * 2));
      tmp.setUint8(3, bd.getUint8(i * 2 + 1));
      _data.add(tmp.getFloat32(0, Endian.little));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    final tmp = ByteData(4);
    for (final v in _data) {
      tmp.setFloat32(0, v, Endian.little);
      // Take the upper two bytes of the Float32 (truncates mantissa from
      // 23 bits to 7 — the BFloat16 wire format).
      buffer.writeByte(tmp.getUint8(2));
      buffer.writeByte(tmp.getUint8(3));
    }
  }

  @override
  double valueAt(int i) => _data[i];

  @override
  void addValue(Object? value) {
    if (value is double) {
      _data.add(value);
    } else if (value is num) {
      _data.add(value.toDouble());
    } else {
      throw ArgumentError(
          'BFloat16 column expects num, got ${value.runtimeType}');
    }
  }

  @override
  void reset() => _data.clear();
}
