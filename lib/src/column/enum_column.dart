// Enum8 / Enum16 — store values as Int8 / Int16 on the wire.
//
// The decoded value surfaced by `valueAt` is the enum's *name*, not the raw
// integer. `addValue` accepts either the name (looked up in the type's map,
// erroring on an unknown name) or the raw integer (validated against the
// declared set).

import 'dart:typed_data';

import '../errors.dart';
import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

// Parses `Enum8('a' = 1, 'b' = 2)` into name<->value maps: a `\` inside a
// quoted name escapes the next char
// (so `\'` -> `'`, `\\` -> `\`), the backslash itself being dropped.
({Map<String, int> iv, Map<int, String> vi}) parseEnumType(String typeName) {
  final open = typeName.indexOf('(');
  final close = typeName.lastIndexOf(')');
  if (open < 0 || close < 0 || close < open) {
    throw ColumnConverterError(
        op: 'parseEnum', hint: 'invalid Enum', from: typeName, to: 'Enum');
  }
  final src = typeName.substring(open + 1, close);
  final iv = <String, int>{};
  final vi = <int, String>{};

  int i = 0;
  final n = src.length;
  while (i < n) {
    // Skip whitespace and commas between entries.
    while (i < n && (src[i] == ' ' || src[i] == ',')) {
      i++;
    }
    if (i >= n) break;
    if (src[i] != "'") {
      throw ColumnConverterError(
          op: 'parseEnum',
          hint: "expected quoted name at offset $i",
          from: typeName,
          to: 'Enum');
    }
    i++; // consume opening quote
    final name = StringBuffer();
    while (i < n && src[i] != "'") {
      if (src[i] == r'\' && i + 1 < n) {
        name.write(src[i + 1]); // drop the backslash, keep escaped char
        i += 2;
      } else {
        name.write(src[i]);
        i++;
      }
    }
    i++; // consume closing quote
    // Skip whitespace up to '='.
    while (i < n && src[i] == ' ') {
      i++;
    }
    if (i >= n || src[i] != '=') {
      throw ColumnConverterError(
          op: 'parseEnum',
          hint: "expected '=' after name '${name.toString()}'",
          from: typeName,
          to: 'Enum');
    }
    i++; // consume '='
    while (i < n && src[i] == ' ') {
      i++;
    }
    final numStart = i;
    if (i < n && (src[i] == '-' || src[i] == '+')) i++;
    while (i < n && src[i].codeUnitAt(0) >= 0x30 && src[i].codeUnitAt(0) <= 0x39) {
      i++;
    }
    final value = int.parse(src.substring(numStart, i));
    final key = name.toString();
    iv[key] = value;
    vi[value] = key;
  }
  if (iv.isEmpty) {
    throw ColumnConverterError(
        op: 'parseEnum',
        hint: 'Enum type must have at least one value',
        from: typeName,
        to: 'Enum');
  }
  return (iv: iv, vi: vi);
}

abstract class _EnumColumnBase extends Column<String> {
  @override
  final String name;
  final String _typeName;
  final Map<String, int> _iv;
  final Map<int, String> _vi;
  final List<int> _data = [];

  _EnumColumnBase(this.name, this._typeName, ({Map<String, int> iv, Map<int, String> vi} ) maps)
      : _iv = maps.iv,
        _vi = maps.vi;

  @override
  String get type => _typeName;
  @override
  int get rowCount => _data.length;
  @override
  void reset() => _data.clear();

  // Returns the enum *name* for row i. Falls back
  // to the raw integer as a string if the value is not in the declared set.
  @override
  String valueAt(int i) => _vi[_data[i]] ?? _data[i].toString();

  @override
  void addValue(Object? value) {
    if (value is String) {
      final v = _iv[value];
      if (v == null) {
        throw ColumnConverterError(
            op: 'addValue',
            hint: "unknown enum name '$value'",
            from: 'String',
            to: _typeName);
      }
      _data.add(v);
    } else if (value is int) {
      if (!_vi.containsKey(value)) {
        throw ColumnConverterError(
            op: 'addValue',
            hint: 'unknown enum value $value',
            from: 'int',
            to: _typeName);
      }
      _data.add(value);
    } else if (value == null) {
      // Default to the first declared value (lenient, like the other columns'
      // handling of null).
      _data.add(_vi.keys.first);
    } else {
      throw ColumnConverterError(
          op: 'addValue',
          hint: 'expected String name or int value',
          from: value.runtimeType.toString(),
          to: _typeName);
    }
  }
}

class Enum8Column extends _EnumColumnBase {
  Enum8Column(String name, String typeName)
      : super(name, typeName, parseEnumType(typeName));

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
}

class Enum16Column extends _EnumColumnBase {
  Enum16Column(String name, String typeName)
      : super(name, typeName, parseEnumType(typeName));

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
}
