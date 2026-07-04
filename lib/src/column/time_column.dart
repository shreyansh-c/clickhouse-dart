// Time  — Int32 wire (seconds since midnight 00:00:00).
// Time64(N) — Int64 wire with precision N (like DateTime64).
// Both return Dart Duration.

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import 'column.dart';

// ── Time ─────────────────────────────────────────────────────────────────────

class TimeColumn extends Column<Duration> {
  @override
  final String name;

  final List<int> _seconds = []; // raw Int32 values (seconds since midnight)

  TimeColumn(this.name);

  @override
  String get type => 'Time';

  @override
  int get rowCount => _seconds.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 4);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _seconds.add(bd.getInt32(i * 4, Endian.little));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    final bd = ByteData(4);
    for (final v in _seconds) {
      bd.setInt32(0, v, Endian.little);
      buffer.writeRaw(bd.buffer.asUint8List());
    }
  }

  @override
  Duration valueAt(int i) => Duration(seconds: _seconds[i]);

  @override
  void reset() => _seconds.clear();

  @override
  void addValue(Object? value) {
    if (value == null) {
      _seconds.add(0);
    } else if (value is Duration) {
      _seconds.add(value.inSeconds);
    } else if (value is int) {
      _seconds.add(value);
    } else {
      throw ArgumentError('Expected Duration or int for Time, got ${value.runtimeType}');
    }
  }
}

// ── Time64 ───────────────────────────────────────────────────────────────────

class Time64Column extends Column<Duration> {
  @override
  final String name;

  final String _typeName;
  final int _precision; // 0=seconds, 3=ms, 6=µs, 9=ns
  final List<int> _ticks = [];

  Time64Column(this.name, this._typeName, this._precision);

  static Time64Column parse(String typeName, String columnName) {
    // Time64(N) or Time64(N, 'timezone') — we only care about precision
    final inner = typeName.substring('Time64('.length, typeName.length - 1);
    final parts = inner.split(',');
    final precision = int.parse(parts[0].trim());
    return Time64Column(columnName, typeName, precision);
  }

  @override
  String get type => _typeName;

  @override
  int get rowCount => _ticks.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 8);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _ticks.add(bd.getInt64(i * 8, Endian.little));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    final bd = ByteData(8);
    for (final v in _ticks) {
      bd.setInt64(0, v, Endian.little);
      buffer.writeRaw(bd.buffer.asUint8List());
    }
  }

  @override
  Duration valueAt(int i) => _ticksToDuration(_ticks[i]);

  Duration _ticksToDuration(int ticks) {
    switch (_precision) {
      case 0:
        return Duration(seconds: ticks);
      case 3:
        return Duration(milliseconds: ticks);
      case 6:
        return Duration(microseconds: ticks);
      case 9:
        // Dart Duration max precision is microseconds; truncate nanoseconds.
        return Duration(microseconds: ticks ~/ 1000);
      default:
        // Generic: compute microseconds from precision
        if (_precision < 6) {
          final factor = _pow10(6 - _precision);
          return Duration(microseconds: ticks * factor);
        } else {
          final divisor = _pow10(_precision - 6);
          return Duration(microseconds: ticks ~/ divisor);
        }
    }
  }

  static int _pow10(int n) {
    int result = 1;
    for (int i = 0; i < n; i++) {
      result *= 10;
    }
    return result;
  }

  @override
  void reset() => _ticks.clear();

  @override
  void addValue(Object? value) {
    if (value == null) {
      _ticks.add(0);
    } else if (value is Duration) {
      _ticks.add(_durationToTicks(value));
    } else if (value is int) {
      _ticks.add(value);
    } else {
      throw ArgumentError('Expected Duration or int for Time64, got ${value.runtimeType}');
    }
  }

  int _durationToTicks(Duration d) {
    switch (_precision) {
      case 0:
        return d.inSeconds;
      case 3:
        return d.inMilliseconds;
      case 6:
        return d.inMicroseconds;
      case 9:
        return d.inMicroseconds * 1000;
      default:
        if (_precision < 6) {
          final divisor = _pow10(6 - _precision);
          return d.inMicroseconds ~/ divisor;
        } else {
          final factor = _pow10(_precision - 6);
          return d.inMicroseconds * factor;
        }
    }
  }
}
