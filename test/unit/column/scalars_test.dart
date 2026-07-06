// Unit round-trip coverage for scalar columns (integers, big integers, floats,
// bool, string) plus the Nothing/QBit edge columns.
import 'dart:typed_data';

import 'package:clickhouse_dart/src/column/qbit_column.dart';
import 'package:clickhouse_dart/src/protocol/buffer.dart';
import 'package:clickhouse_dart/src/protocol/reader.dart';
import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  group('integers', () {
    test('signed widths round-trip incl. bounds', () async {
      expect((await roundTripColumn('Int8', [0, 127, -128, null]))
          .let((c) => [for (var i = 0; i < 4; i++) c.valueAt(i)]),
          equals([0, 127, -128, 0]));
      expect((await roundTripColumn('Int16', [-32768, 32767]))
          .let((c) => [c.valueAt(0), c.valueAt(1)]),
          equals([-32768, 32767]));
      expect((await roundTripColumn('Int32', [-2147483648, 2147483647]))
          .let((c) => [c.valueAt(0), c.valueAt(1)]),
          equals([-2147483648, 2147483647]));
      expect((await roundTripColumn('Int64', [-9007199254740991, 42]))
          .let((c) => [c.valueAt(0), c.valueAt(1)]),
          equals([-9007199254740991, 42]));
    });

    test('unsigned widths mask on overflow', () async {
      // UInt8 masks & 0xFF, UInt16 masks & 0xFFFF.
      expect((await roundTripColumn('UInt8', [0, 255, 256, -1]))
          .let((c) => [for (var i = 0; i < 4; i++) c.valueAt(i)]),
          equals([0, 255, 0, 255]));
      expect((await roundTripColumn('UInt16', [0, 65535, 65536]))
          .let((c) => [c.valueAt(0), c.valueAt(1), c.valueAt(2)]),
          equals([0, 65535, 0]));
      expect((await roundTripColumn('UInt32', [4294967295]))
          .let((c) => c.valueAt(0)), equals(4294967295));
    });

    test('128/256-bit use BigInt (signed + unsigned)', () async {
      final big = BigInt.parse('123456789012345678901234567890');
      final neg = BigInt.parse('-98765432109876543210');
      expect((await roundTripColumn('UInt128', [big])).valueAt(0), equals(big));
      expect((await roundTripColumn('Int128', [neg])).valueAt(0), equals(neg));
      final huge = BigInt.parse(
          '11579208923731619542357098500868790785326998466564056403945758400791312963993');
      expect((await roundTripColumn('UInt256', [huge])).valueAt(0), equals(huge));
      expect((await roundTripColumn('Int256', [neg])).valueAt(0), equals(neg));
    });

    test('null adds zero', () async {
      expect((await roundTripColumn('UInt128', [null])).valueAt(0),
          equals(BigInt.zero));
      expect((await roundTripColumn('Int64', [null])).valueAt(0), equals(0));
    });
  });

  group('floats', () {
    test('Float32/Float64 round-trip representable values', () async {
      expect((await roundTripColumn('Float64', [1.5, -2.25, 0.0, null]))
          .let((c) => [for (var i = 0; i < 4; i++) c.valueAt(i)]),
          equals([1.5, -2.25, 0.0, 0.0]));
      final f32 = await roundTripColumn('Float32', [1.5, -0.5]);
      expect(f32.valueAt(0), closeTo(1.5, 1e-7));
      expect(f32.valueAt(1), closeTo(-0.5, 1e-7));
    });

    test('Float accepts int (num coercion)', () async {
      expect((await roundTripColumn('Float64', [3])).valueAt(0), equals(3.0));
    });

    test('BFloat16 round-trips (lossy mantissa)', () async {
      final c = await roundTripColumn('BFloat16', [1.5, 2.0, -3.0]);
      expect(c.valueAt(0), closeTo(1.5, 1e-6));
      expect(c.valueAt(1), closeTo(2.0, 1e-6));
      expect(c.valueAt(2), closeTo(-3.0, 1e-6));
    });
  });

  group('bool', () {
    test('round-trips incl. null→false', () async {
      final c = await roundTripColumn('Bool', [true, false, null]);
      expect([c.valueAt(0), c.valueAt(1), c.valueAt(2)],
          equals([true, false, false]));
    });

    test('Boolean alias resolves', () async {
      expect((await roundTripColumn('Boolean', [true])).valueAt(0), isTrue);
    });
  });

  group('string', () {
    test('round-trips empty / unicode / long', () async {
      final long = 'x' * 5000;
      final c = await roundTripColumn('String', ['', 'héllo→✓', long, null]);
      expect(c.valueAt(0), equals(''));
      expect(c.valueAt(1), equals('héllo→✓'));
      expect(c.valueAt(2), equals(long));
      expect(c.valueAt(3), equals('')); // null → empty
    });
  });

  group('Nothing', () {
    test('every row decodes as null', () async {
      final c = await roundTripColumn('Nothing', [null, null, null]);
      expect(c.rowCount, equals(3));
      expect(c.valueAt(0), isNull);
      expect(c.valueAt(2), isNull);
    });
  });

  group('QBit (unsupported stub)', () {
    test('read/write/add all throw UnsupportedError', () {
      final c = QBitColumn('c', 'QBit(Float32, 8)');
      expect(() => c.addValue([1, 2]), throwsA(isA<UnsupportedError>()));
      expect(() => c.encode(ClickHouseBuffer()),
          throwsA(isA<UnsupportedError>()));
      expect(() => c.decode(ClickHouseReader.fromBytes(Uint8List(0)), 1),
          throwsA(isA<UnsupportedError>()));
      c.reset(); // no-op, must not throw
      expect(c.valueAt(0), isNull);
      expect(c.rowCount, equals(0));
      expect(c.type, equals('QBit(Float32, 8)'));
    });
  });
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
