// Timezone offset resolution for DateTime / DateTime64 columns.
//
// server's (or a per-query user) IANA timezone. We use `package:timezone`,
// which ships the full IANA database and is
// therefore DST-correct — the UTC offset is resolved *for the specific
// instant*, not as a single fixed offset per zone.
//
// The IANA database (~1 MB) is initialised lazily on the first non-UTC,
// non-numeric lookup, so LZ4/UTC-only workloads pay nothing. If a zone name is
// unknown to the database (or init fails), we fall back to a small fixed-offset
// table and numeric `±HH:MM` parsing, matching the previous behaviour.

import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

bool _initialized = false;
final Map<String, tz.Location?> _cache = {};

void _ensureInitialised() {
  if (_initialized) return;
  try {
    tzdata.initializeTimeZones();
  } catch (_) {
    // Already initialised by the host app, or data unavailable — the lookup
    // below will simply fall back to the fixed table.
  }
  _initialized = true;
}

tz.Location? _lookup(String name) {
  if (_cache.containsKey(name)) return _cache[name];
  _ensureInitialised();
  tz.Location? loc;
  try {
    loc = tz.getLocation(name);
  } catch (_) {
    loc = null;
  }
  _cache[name] = loc;
  return loc;
}

/// DST-aware UTC offset (in seconds) for [tzName] at the given UTC instant
/// [epochSeconds]. Returns 0 for UTC / empty. Numeric offsets like `+05:30`
/// are parsed directly; IANA names go through `package:timezone`; unknown
/// names fall back to a fixed-offset table.
int offsetSecondsForTimezone(String tzName, int epochSeconds) {
  if (tzName.isEmpty || tzName == 'UTC' || tzName == 'Etc/UTC' || tzName == 'Z') {
    return 0;
  }
  // Synthetic fixed-offset names ClickHouse emits for whole-second offsets that
  // have no IANA name, e.g. "Fixed/UTC+05:30:15". These are NOT in the tzdata,
  // so `getLocation` would throw — parse them directly.
  final fixed =
      RegExp(r'^Fixed/UTC([+-])(\d{2}):(\d{2}):(\d{2})$').firstMatch(tzName);
  if (fixed != null) {
    final sign = fixed.group(1) == '-' ? -1 : 1;
    final h = int.parse(fixed.group(2)!);
    final m = int.parse(fixed.group(3)!);
    final s = int.parse(fixed.group(4)!);
    return sign * (h * 3600 + m * 60 + s);
  }
  // Numeric ±HH[:]MM offset (e.g. "+05:30", "-08").
  final m = RegExp(r'^([+-])(\d{1,2}):?(\d{2})?$').firstMatch(tzName);
  if (m != null) {
    final sign = m.group(1) == '-' ? -1 : 1;
    final h = int.parse(m.group(2)!);
    final mm = m.group(3) == null ? 0 : int.parse(m.group(3)!);
    return sign * (h * 3600 + mm * 60);
  }
  // Full IANA resolution (DST-correct for the instant).
  final loc = _lookup(tzName);
  if (loc != null) {
    return loc.timeZone(epochSeconds * 1000).offset.inSeconds;
  }
  // Fixed-offset fallback for zones the database doesn't know.
  return _fallbackTable[tzName] ?? 0;
}

const Map<String, int> _fallbackTable = <String, int>{
  'Europe/London': 0,
  'Europe/Berlin': 3600,
  'Europe/Paris': 3600,
  'Europe/Moscow': 10800,
  'Asia/Dubai': 14400,
  'Asia/Kolkata': 19800,
  'Asia/Shanghai': 28800,
  'Asia/Singapore': 28800,
  'Asia/Hong_Kong': 28800,
  'Asia/Tokyo': 32400,
  'Asia/Seoul': 32400,
  'Australia/Sydney': 36000,
  'Pacific/Auckland': 43200,
  'America/Halifax': -14400,
  'America/New_York': -18000,
  'America/Chicago': -21600,
  'America/Denver': -25200,
  'America/Los_Angeles': -28800,
  'America/Anchorage': -32400,
  'Pacific/Honolulu': -36000,
};
