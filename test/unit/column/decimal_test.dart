// Unit round-trip coverage for Decimal across all four backing widths.
import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  test('Decimal32 (P<=9) normalizes to scale', () async {
    final c = await roundTripColumn('Decimal(9, 2)', ['12.34', '-1', '0', null]);
    expect(c.valueAt(0), equals('12.34'));
    expect(c.valueAt(1), equals('-1.00'));
    expect(c.valueAt(2), equals('0.00'));
    expect(c.valueAt(3), equals('0.00')); // null → zero
  });

  test('Decimal64 (P<=18) truncates excess fractional digits', () async {
    final c = await roundTripColumn('Decimal(18, 2)', ['1.239', '3.1']);
    expect(c.valueAt(0), equals('1.23')); // truncated, not rounded
    expect(c.valueAt(1), equals('3.10'));
  });

  test('Decimal128 (P<=38) pads to scale', () async {
    final c = await roundTripColumn('Decimal(38, 10)', ['1.23456789']);
    expect(c.valueAt(0), equals('1.2345678900'));
  });

  test('Decimal256 (P<=76) handles very large magnitudes', () async {
    const big = '12345678901234567890.12345';
    final c = await roundTripColumn('Decimal(50, 5)', [big]);
    expect(c.valueAt(0), equals(big));
  });

  test('scale 0 has no decimal point', () async {
    final c = await roundTripColumn('Decimal(38, 0)',
        ['123456789012345678901234567890']);
    expect(c.valueAt(0), equals('123456789012345678901234567890'));
  });
}
