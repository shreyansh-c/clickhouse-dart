// Interval*(N) — backed by Int64 on the wire, read-only.
// Returns a human-readable string like "3 Days" or "1 Month".

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

const _validKinds = {
  'IntervalNanosecond',
  'IntervalMicrosecond',
  'IntervalMillisecond',
  'IntervalSecond',
  'IntervalMinute',
  'IntervalHour',
  'IntervalDay',
  'IntervalWeek',
  'IntervalMonth',
  'IntervalQuarter',
  'IntervalYear',
};

class IntervalColumn extends Column<String> {
  @override
  final String name;

  final String _typeName;
  final List<int> _data = [];

  IntervalColumn(this.name, this._typeName) {
    if (!_validKinds.contains(_typeName)) {
      throw ArgumentError('Unknown interval type: $_typeName');
    }
  }

  String get _unit => _typeName.substring('Interval'.length);

  @override
  String get type => _typeName;

  @override
  int get rowCount => _data.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 8);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _data.add(bd.getInt64(i * 8, Endian.little));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    // Interval columns are read-only; encode is a no-op.
  }

  @override
  String valueAt(int i) {
    final v = _data[i];
    final plural = v != 1 ? 's' : '';
    return '$v $_unit$plural';
  }

  @override
  void reset() => _data.clear();

  @override
  void addValue(Object? value) {
    throw UnsupportedError(
        'clickhouse: Interval column "$name" is read-only; data type values can\'t be stored in tables');
  }
}
