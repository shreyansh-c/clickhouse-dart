// Unit round-trip coverage for UUID / IPv4 / IPv6.
import 'dart:typed_data';

import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  group('UUID', () {
    test('round-trips a canonical string', () async {
      const u = '61f0c404-5cb3-11e7-907b-a6006ad3dba0';
      final c = await roundTripColumn('UUID', [u, null]);
      expect(c.valueAt(0), equals(u));
      expect(c.valueAt(1), equals('00000000-0000-0000-0000-000000000000'));
    });

    test('accepts a raw 16-byte Uint8List', () async {
      final bytes = Uint8List.fromList(List<int>.generate(16, (i) => i));
      final c = await roundTripColumn('UUID', [bytes]);
      expect(c.valueAt(0), equals('00010203-0405-0607-0809-0a0b0c0d0e0f'));
    });
  });

  group('IPv4', () {
    test('round-trips dotted-quad, null → 0.0.0.0', () async {
      final c = await roundTripColumn('IPv4', ['192.168.1.1', '8.8.8.8', null]);
      expect(c.valueAt(0), equals('192.168.1.1'));
      expect(c.valueAt(1), equals('8.8.8.8'));
      expect(c.valueAt(2), equals('0.0.0.0'));
    });
  });

  group('IPv6', () {
    test('round-trips and expands to full 8-group form', () async {
      final c = await roundTripColumn('IPv6', ['::1', '2001:db8::1', null]);
      expect(c.valueAt(0), equals('0000:0000:0000:0000:0000:0000:0000:0001'));
      expect(c.valueAt(1), equals('2001:0db8:0000:0000:0000:0000:0000:0001'));
      expect(c.valueAt(2), equals('0000:0000:0000:0000:0000:0000:0000:0000'));
    });
  });
}
