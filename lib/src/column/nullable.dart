// Nullable(T) — null-mask column (UInt8, 1=null) followed by the inner T column.

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

class NullableColumn extends Column<Object?> {
  @override
  final String name;

  final Column<Object?> _inner;
  final List<bool> _nulls = [];

  NullableColumn(this.name, this._inner);

  @override
  String get type => 'Nullable(${_inner.type})';
  @override
  int get rowCount => _nulls.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final mask = await reader.readBytes(rows);
    for (final b in mask) {
      _nulls.add(b == 1);
    }
    await _inner.decode(reader, rows);
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final isNull in _nulls) {
      buffer.writeByte(isNull ? 1 : 0);
    }
    _inner.encode(buffer);
  }

  @override
  Object? valueAt(int i) => _nulls[i] ? null : _inner.valueAt(i);

  @override
  void reset() {
    _nulls.clear();
    _inner.reset();
  }

  @override
  void addValue(Object? value) {
    _nulls.add(value == null);
    _inner.addValue(value); // null → inner adds zero/default placeholder
  }

  // Forward state prefix to inner column (needed if inner is LowCardinality).
  @override
  Future<void> readStatePrefix(ClickHouseReader reader) =>
      _inner.readStatePrefix(reader);
  @override
  void writeStatePrefix(ClickHouseBuffer buffer) =>
      _inner.writeStatePrefix(buffer);
}
