// Bool is an alias of UInt8 on the wire (0 = false, 1 = true).
import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

class BoolColumn extends Column<bool> {
  @override
  final String name;
  final List<bool> _data = [];

  BoolColumn(this.name);

  @override
  String get type => 'Bool';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows);
    for (final b in bytes) {
      _data.add(b != 0);
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final v in _data) {
      buffer.writeByte(v ? 1 : 0);
    }
  }

  @override
  bool valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add((value as bool?) ?? false);
}
