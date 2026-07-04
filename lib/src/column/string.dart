import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

class StringColumn extends Column<String> {
  @override
  final String name;
  final List<String> _data = [];

  StringColumn(this.name);

  @override
  String get type => 'String';
  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    for (int i = 0; i < rows; i++) {
      _data.add(await reader.readString());
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final s in _data) {
      buffer.writeString(s);
    }
  }

  @override
  String valueAt(int i) => _data[i];
  @override
  void reset() => _data.clear();
  @override
  void addValue(Object? value) => _data.add((value as String?) ?? '');
}
