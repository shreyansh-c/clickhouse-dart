// QBit(ElementType, Dimension) — quantized bit column for vector embeddings.
// The binary format is highly specialized (bit-sliced quantization).
// Reading/writing is not supported; this stub ensures the type name is
// recognised and provides a clear error instead of UnsupportedColumnTypeException.

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

class QBitColumn extends Column<Object?> {
  @override
  final String name;
  final String _typeName;

  QBitColumn(this.name, this._typeName);

  @override
  String get type => _typeName;

  @override
  int get rowCount => 0;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) {
    throw UnsupportedError(
        'clickhouse: QBit column "$name" is not supported for reading. '
        'Use a Float32Array column or convert to Array(Float32) instead.');
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    throw UnsupportedError('clickhouse: QBit column "$name" is not supported for writing.');
  }

  @override
  Object? valueAt(int i) => null;

  @override
  void reset() {}

  @override
  void addValue(Object? value) {
    throw UnsupportedError('clickhouse: QBit column "$name" is not supported for writing.');
  }
}
