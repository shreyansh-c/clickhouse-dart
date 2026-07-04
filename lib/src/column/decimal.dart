// Decimal(P,S) — wire: Int32/Int64/Int128/Int256 LE depending on precision.
// Returns a String formatted to S decimal places.

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

class DecimalColumn extends Column<String> {
  @override
  final String name;
  @override
  final String type;
  final int precision;
  final int scale;
  final int _byteSize; // 4, 8, 16, or 32
  final List<String> _data = [];

  DecimalColumn._(this.name, this.type, this.precision, this.scale, this._byteSize);

  static DecimalColumn parse(String typeName, String colName) {
    // typeName = 'Decimal(P, S)'
    final inner = typeName.substring('Decimal('.length, typeName.length - 1);
    final parts = inner.split(',');
    if (parts.length != 2) {
      throw ArgumentError('Invalid Decimal type: $typeName');
    }
    final p = int.parse(parts[0].trim());
    final s = int.parse(parts[1].trim());
    int byteSize;
    if (p <= 9) {
      byteSize = 4;
    } else if (p <= 18) {
      byteSize = 8;
    } else if (p <= 38) {
      byteSize = 16;
    } else {
      byteSize = 32;
    }
    return DecimalColumn._(colName, typeName, p, s, byteSize);
  }

  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * _byteSize);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      final offset = i * _byteSize;
      BigInt raw;
      switch (_byteSize) {
        case 4:
          raw = BigInt.from(bd.getInt32(offset, Endian.little));
        case 8:
          raw = BigInt.from(bd.getInt64(offset, Endian.little));
        case 16:
          raw = _readInt128(bytes, offset);
        default:
          raw = _readInt256(bytes, offset);
      }
      _data.add(_formatDecimal(raw, scale));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final s in _data) {
      final raw = _parseDecimal(s, scale);
      _writeIntN(buffer, raw, _byteSize);
    }
  }

  @override
  String valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add(value?.toString() ?? '0');
}

// ── BigInt helpers ────────────────────────────────────────────────────────────

BigInt _uint64ToBigInt(int v) {
  if (v >= 0) return BigInt.from(v);
  return BigInt.from(v) + (BigInt.one << 64);
}

BigInt _readInt128(Uint8List bytes, int offset) {
  final bd = ByteData.sublistView(bytes);
  final lo = bd.getUint64(offset, Endian.little);
  final hi = bd.getInt64(offset + 8, Endian.little);
  return (BigInt.from(hi) << 64) | _uint64ToBigInt(lo);
}

BigInt _readInt256(Uint8List bytes, int offset) {
  final bd = ByteData.sublistView(bytes);
  final lo0 = bd.getUint64(offset, Endian.little);
  final lo1 = bd.getUint64(offset + 8, Endian.little);
  final lo2 = bd.getUint64(offset + 16, Endian.little);
  final hi = bd.getInt64(offset + 24, Endian.little);
  return (BigInt.from(hi) << 192) |
      (_uint64ToBigInt(lo2) << 128) |
      (_uint64ToBigInt(lo1) << 64) |
      _uint64ToBigInt(lo0);
}

String _formatDecimal(BigInt value, int scale) {
  if (scale == 0) return value.toString();
  final negative = value < BigInt.zero;
  String digits = value.abs().toString();
  while (digits.length <= scale) {
    digits = '0$digits';
  }
  final intPart = digits.substring(0, digits.length - scale);
  final fracPart = digits.substring(digits.length - scale);
  return '${negative ? '-' : ''}$intPart.$fracPart';
}

BigInt _parseDecimal(String s, int scale) {
  final neg = s.startsWith('-');
  final abs = neg ? s.substring(1) : s;
  final dotIdx = abs.indexOf('.');
  BigInt raw;
  if (dotIdx < 0) {
    raw = BigInt.parse(abs) * _pow10(scale);
  } else {
    final intPart = abs.substring(0, dotIdx);
    var fracPart = abs.substring(dotIdx + 1);
    if (fracPart.length > scale) {
      fracPart = fracPart.substring(0, scale);
    } else {
      while (fracPart.length < scale) {
        fracPart += '0';
      }
    }
    raw = BigInt.parse(intPart) * _pow10(scale) + BigInt.parse(fracPart);
  }
  return neg ? -raw : raw;
}

BigInt _pow10(int n) {
  var result = BigInt.one;
  for (int i = 0; i < n; i++) {
    result *= BigInt.from(10);
  }
  return result;
}

void _writeIntN(ClickHouseBuffer buffer, BigInt value, int byteSize) {
  // Write as little-endian two's complement
  var v = value;
  if (v < BigInt.zero) {
    // Convert to two's complement for byteSize bytes
    v = v + (BigInt.one << (byteSize * 8));
  }
  for (int i = 0; i < byteSize; i++) {
    buffer.writeByte((v & BigInt.from(0xFF)).toInt());
    v >>= 8;
  }
}
