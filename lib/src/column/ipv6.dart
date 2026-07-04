// IPv6 — 16 bytes big-endian → colon-hex String (uncompressed form).

import 'dart:io';
import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

class IPv6Column extends Column<String> {
  @override
  final String name;
  // Store raw 16-byte arrays internally; format on valueAt()
  final List<Uint8List> _data = [];

  IPv6Column(this.name);

  @override
  String get type => 'IPv6';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 16);
    for (int i = 0; i < rows; i++) {
      _data.add(Uint8List.fromList(bytes.sublist(i * 16, (i + 1) * 16)));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final raw in _data) {
      buffer.writeRaw(raw);
    }
  }

  @override
  String valueAt(int i) => _formatIPv6(_data[i]);

  @override
  void reset() => _data.clear();

  @override
  void addValue(Object? value) {
    final s = (value as String?) ?? '::';
    _data.add(_parseIPv6(s));
  }
}

String _formatIPv6(Uint8List raw) {
  // Format as full uncompressed colon-hex (8 groups of 4 hex digits)
  final groups = <String>[];
  for (int g = 0; g < 8; g++) {
    final hi = raw[g * 2];
    final lo = raw[g * 2 + 1];
    groups.add(((hi << 8) | lo).toRadixString(16).padLeft(4, '0'));
  }
  return groups.join(':');
}

Uint8List _parseIPv6(String s) {
  // Use InternetAddress to handle all IPv6 formats including ::
  try {
    final addr = InternetAddress(s, type: InternetAddressType.IPv6);
    final raw = addr.rawAddress; // 16 bytes big-endian
    if (raw.length == 16) return Uint8List.fromList(raw);
  } catch (_) {}
  return Uint8List(16);
}
