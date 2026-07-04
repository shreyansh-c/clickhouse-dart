// DateTime    — UInt32, Unix seconds.
// DateTime64  — Int64, sub-second ticks at a given precision.
//
// Timezone handling:
//   The wire format is timezone-independent (always UTC ticks). When the server
//   has a configured timezone (or the user sets a per-query override), `valueAt`
//   returns a UTC-flagged DateTime whose wall-clock fields match that timezone.
//   Offsets are resolved DST-correctly for the specific instant via
//   `offsetSecondsForTimezone` (backed by `package:timezone`'s full IANA DB).

import 'dart:typed_data';

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import '../protocol/server_context.dart';
import '../protocol/timezones.dart';
import 'column.dart';

class DateTimeColumn extends Column<DateTime> {
  @override
  final String name;
  final String timezone;
  final ServerContext _sc;
  final List<int> _epochSeconds = []; // wire value: Unix seconds (UTC).

  DateTimeColumn(this.name,
      {this.timezone = 'UTC', ServerContext sc = defaultServerContext})
      : _sc = sc;

  static DateTimeColumn parse(
    String typeName,
    String columnName, [
    ServerContext sc = defaultServerContext,
  ]) {
    if (typeName == 'DateTime') {
      return DateTimeColumn(columnName, timezone: sc.timezone, sc: sc);
    }
    final tz = typeName.substring("DateTime('".length, typeName.length - 2);
    return DateTimeColumn(columnName, timezone: tz, sc: sc);
  }

  @override
  String get type => timezone == 'UTC' ? 'DateTime' : "DateTime('$timezone')";
  @override
  int get rowCount => _epochSeconds.length;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    final bytes = await reader.readBytes(rows * 4);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < rows; i++) {
      _epochSeconds.add(bd.getUint32(i * 4, Endian.little));
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final secs in _epochSeconds) {
      buffer.writeInt32(secs);
    }
  }

  @override
  DateTime valueAt(int i) {
    final secs = _epochSeconds[i];
    // Apply effective timezone (user override → server tz → column tz).
    final tz = _sc.userTimezone ?? timezone;
    final offsetSec = offsetSecondsForTimezone(tz, secs);
    if (offsetSec == 0) {
      return DateTime.fromMillisecondsSinceEpoch(secs * 1000, isUtc: true);
    }
    // Return a UTC DateTime shifted by the timezone offset so the local
    // wall-clock fields match the server's timezone.
    return DateTime.fromMillisecondsSinceEpoch((secs + offsetSec) * 1000, isUtc: true);
  }

  @override
  void reset() => _epochSeconds.clear();

  @override
  void addValue(Object? value) {
    if (value == null) {
      _epochSeconds.add(0);
    } else if (value is DateTime) {
      _epochSeconds.add(value.toUtc().millisecondsSinceEpoch ~/ 1000);
    } else if (value is int) {
      _epochSeconds.add(value);
    } else if (value is String) {
      _epochSeconds.add(DateTime.parse(value).toUtc().millisecondsSinceEpoch ~/ 1000);
    } else {
      throw ArgumentError('DateTime column expects DateTime/int/String, got ${value.runtimeType}');
    }
  }
}

class DateTime64Column extends Column<DateTime> {
  @override
  final String name;
  final int precision;
  final String timezone;
  final ServerContext _sc;
  // Wire ticks (int64) at column precision. We keep raw ticks to preserve
  // precision > 6 (where DateTime's microsecond resolution loses bits).
  final List<int> _ticks = [];

  DateTime64Column(this.name,
      {this.precision = 3,
      this.timezone = 'UTC',
      ServerContext sc = defaultServerContext})
      : _sc = sc;

  static DateTime64Column parse(
    String typeName,
    String columnName, [
    ServerContext sc = defaultServerContext,
  ]) {
    final inner =
        typeName.substring('DateTime64('.length, typeName.length - 1);
    final parts = inner.split(',');
    final precision = int.parse(parts[0].trim());
    String tz = sc.timezone;
    if (parts.length > 1) {
      tz = parts[1].trim().replaceAll("'", '');
    }
    return DateTime64Column(columnName,
        precision: precision, timezone: tz, sc: sc);
  }

  @override
  String get type => "DateTime64($precision, '$timezone')";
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
    for (final t in _ticks) {
      buffer.writeInt64(t);
    }
  }

  // Wire ticks → DateTime, applying timezone.
  // For precision ≤ 6, multiply-then-divide is safe.
  // For precision > 6, we DIVIDE first to avoid int overflow, then convert to micros.
  @override
  DateTime valueAt(int i) {
    final ticks = _ticks[i];
    final int micros;
    if (precision <= 6) {
      // micros = ticks * 10^(6-precision)
      final mul = _pow10(6 - precision);
      micros = ticks * mul;
    } else {
      // ticks are higher-than-microsecond resolution; divide down.
      // We lose sub-microsecond precision here (Dart DateTime is µs-only).
      final div = _pow10(precision - 6);
      micros = ticks ~/ div;
    }
    final tz = _sc.userTimezone ?? timezone;
    final offsetSec = offsetSecondsForTimezone(tz, micros ~/ 1000000);
    if (offsetSec == 0) {
      return DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true);
    }
    return DateTime.fromMicrosecondsSinceEpoch(
        micros + offsetSec * 1000000, isUtc: true);
  }

  // Raw nanosecond-resolution ticks at column precision. Useful when
  // precision > 6 and the caller needs sub-microsecond detail.
  int rawTicksAt(int i) => _ticks[i];

  @override
  void reset() => _ticks.clear();

  @override
  void addValue(Object? value) {
    if (value == null) {
      _ticks.add(0);
      return;
    }
    if (value is int) {
      // Treat int as raw ticks at column precision.
      _ticks.add(value);
      return;
    }
    if (value is DateTime) {
      final us = value.toUtc().microsecondsSinceEpoch;
      if (precision <= 6) {
        final div = _pow10(6 - precision);
        _ticks.add(us ~/ div);
      } else {
        final mul = _pow10(precision - 6);
        _ticks.add(us * mul);
      }
      return;
    }
    if (value is String) {
      addValue(DateTime.parse(value));
      return;
    }
    throw ArgumentError(
        'DateTime64 column expects DateTime/int/String, got ${value.runtimeType}');
  }

  static int _pow10(int n) {
    int result = 1;
    for (int i = 0; i < n; i++) {
      result *= 10;
    }
    return result;
  }
}
