// Date32 — Int32 signed, days since 1970-01-01 UTC (negative = pre-epoch).

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

class Date32Column extends Column<DateTime> {
  @override
  final String name;
  final List<DateTime> _data = [];

  Date32Column(this.name);

  @override
  String get type => 'Date32';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 4);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      final days = bd.getInt32(i * 4, Endian.little);
      // days * 86400 seconds → milliseconds
      _data.add(DateTime.fromMillisecondsSinceEpoch(days * 86400 * 1000, isUtc: true));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final dt in _data) {
      // Floor-divide (toward negative infinity), not truncate-toward-zero.
      // Dart's `~/` truncates toward zero, which rounds pre-epoch dates the
      // wrong way: `1969-06-15` UTC is ~ -200 days from epoch but
      // `ms ~/ msPerDay` gives `-199` rather than `-200`. Date32 is
      // days-since-1970 with floor semantics.
      final ms = dt.millisecondsSinceEpoch;
      const msPerDay = 86400 * 1000;
      int days = ms ~/ msPerDay;
      if (ms < 0 && ms % msPerDay != 0) days -= 1;
      buffer.writeInt32(days);
    }
  }

  @override
  DateTime valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) =>
      _data.add((value as DateTime?) ?? DateTime.utc(1970));
}
