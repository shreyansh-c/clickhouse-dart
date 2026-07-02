import 'package:test/test.dart';
import 'package:clickhouse_dart/src/protocol/timezones.dart';

void main() {
  group('offsetSecondsForTimezone', () {
    test('UTC and empty are zero', () {
      expect(offsetSecondsForTimezone('UTC', 0), equals(0));
      expect(offsetSecondsForTimezone('', 0), equals(0));
      expect(offsetSecondsForTimezone('Etc/UTC', 0), equals(0));
    });

    test('numeric offsets parse', () {
      expect(offsetSecondsForTimezone('+05:30', 0), equals(19800));
      expect(offsetSecondsForTimezone('-08', 0), equals(-28800));
    });

    test('fixed-offset zone (Asia/Kolkata) is +05:30 (no DST)', () {
      // 2021-06-15 and 2021-12-15 — India has no DST, always +05:30.
      expect(offsetSecondsForTimezone('Asia/Kolkata', 1623715200), equals(19800));
      expect(offsetSecondsForTimezone('Asia/Kolkata', 1639526400), equals(19800));
    });

    test('DST-correct: America/New_York shifts between EST and EDT', () {
      // 2021-01-15 12:00 UTC → EST (-05:00) = -18000
      final winter = offsetSecondsForTimezone('America/New_York', 1610712000);
      // 2021-07-15 12:00 UTC → EDT (-04:00) = -14400
      final summer = offsetSecondsForTimezone('America/New_York', 1626350400);
      expect(winter, equals(-18000));
      expect(summer, equals(-14400));
      // This is the crux — a fixed table cannot produce both.
      expect(winter, isNot(equals(summer)));
    });

    test('DST-correct: Europe/London is 0 in winter, +1h in summer', () {
      final winter = offsetSecondsForTimezone('Europe/London', 1610712000);
      final summer = offsetSecondsForTimezone('Europe/London', 1626350400);
      expect(winter, equals(0));
      expect(summer, equals(3600));
    });

    test('unknown zone falls back to 0', () {
      expect(offsetSecondsForTimezone('Not/AZone', 0), equals(0));
    });

    // "Fixed/UTC±HH:MM:SS" names for whole-second offsets with no IANA name.
    test('Fixed/UTC±HH:MM:SS synthetic offset names parse (issue #1881)', () {
      expect(offsetSecondsForTimezone('Fixed/UTC+05:30:15', 0),
          equals(5 * 3600 + 30 * 60 + 15));
      expect(offsetSecondsForTimezone('Fixed/UTC+05:30:00', 0),
          equals(5 * 3600 + 30 * 60));
      expect(offsetSecondsForTimezone('Fixed/UTC-08:30:00', 0),
          equals(-(8 * 3600 + 30 * 60)));
      expect(offsetSecondsForTimezone('Fixed/UTC+00:00:00', 0), equals(0));
      expect(offsetSecondsForTimezone('Fixed/UTC+14:00:00', 0),
          equals(14 * 3600));
      expect(offsetSecondsForTimezone('Fixed/UTC-12:00:00', 0),
          equals(-12 * 3600));
    });
  });
}
