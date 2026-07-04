// Date — UInt16, days since 1970-01-01 UTC.

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

final _epoch = DateTime.utc(1970, 1, 1);

class DateColumn extends Column<DateTime> {
  @override
  final String name;
  final List<DateTime> _data = [];

  DateColumn(this.name);

  @override
  String get type => 'Date';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 2);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      final days = bd.getUint16(i * 2, Endian.little);
      _data.add(_epoch.add(Duration(days: days)));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final dt in _data) {
      final days = dt.difference(_epoch).inDays;
      buffer.writeByte(days & 0xFF);
      buffer.writeByte((days >> 8) & 0xFF);
    }
  }

  @override
  DateTime valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) =>
      _data.add((value as DateTime?) ?? DateTime.utc(1970, 1, 1));
}
