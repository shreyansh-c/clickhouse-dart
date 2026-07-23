// LZ4 frame write/read round-trips + readLZ4Frame error branches.
import 'dart:math';
import 'dart:typed_data';

import 'package:clickhouse/src/protocol/lz4.dart';
import 'package:test/test.dart';

Uint8List _roundTrip(Uint8List data) {
  final out = <int>[];
  writeLZ4Frame(data, out);
  final (dec, consumed) = readLZ4Frame(Uint8List.fromList(out), 0);
  expect(consumed, equals(out.length));
  return dec;
}

// Round-trip through the high-compression encoder, asserting the frame is a
// standard LZ4 frame the *same* decoder reads back.
Uint8List _roundTripHC(Uint8List data, {int level = 9}) {
  final out = <int>[];
  writeLZ4Frame(data, out, highCompression: true, level: level);
  final (dec, consumed) = readLZ4Frame(Uint8List.fromList(out), 0);
  expect(consumed, equals(out.length));
  return dec;
}

int _frameBodyLen(Uint8List data, {required bool hc, int level = 9}) {
  final out = <int>[];
  writeLZ4Frame(data, out, highCompression: hc, level: level);
  return out.length;
}

Uint8List _validFrame() {
  final out = <int>[];
  writeLZ4Frame(Uint8List.fromList(List.filled(64, 42)), out);
  return Uint8List.fromList(out);
}

void main() {
  test('round-trips empty / compressible / incompressible / mixed data', () {
    expect(_roundTrip(Uint8List(0)), equals(Uint8List(0)));

    final repeated = Uint8List.fromList(List.filled(2000, 65));
    expect(_roundTrip(repeated), equals(repeated));

    final rnd = Random(7);
    final random =
        Uint8List.fromList(List.generate(800, (_) => rnd.nextInt(256)));
    expect(_roundTrip(random), equals(random));

    final mixed =
        Uint8List.fromList(List.generate(3000, (i) => (i ~/ 4) % 17));
    expect(_roundTrip(mixed), equals(mixed));
  });

  group('LZ4HC (high compression)', () {
    test('round-trips empty / compressible / random / mixed via the '
        'standard LZ4 decoder', () {
      expect(_roundTripHC(Uint8List(0)), equals(Uint8List(0)));

      final repeated = Uint8List.fromList(List.filled(4000, 65));
      expect(_roundTripHC(repeated), equals(repeated));

      final rnd = Random(11);
      final random =
          Uint8List.fromList(List.generate(1000, (_) => rnd.nextInt(256)));
      expect(_roundTripHC(random), equals(random));

      final mixed =
          Uint8List.fromList(List.generate(5000, (i) => (i ~/ 3) % 23));
      expect(_roundTripHC(mixed), equals(mixed));
    });

    test('round-trips at several search levels', () {
      final rnd = Random(3);
      // Semi-repetitive data with long-range matches HC should find.
      final data = Uint8List.fromList(List.generate(8000, (i) {
        return i % 500 < 400 ? (i % 500) & 0xFF : rnd.nextInt(256);
      }));
      for (final level in [2, 6, 9, 12]) {
        expect(_roundTripHC(data, level: level), equals(data),
            reason: 'HC round-trip failed at level $level');
      }
    });

    test('achieves a better ratio than plain LZ4 on long-range-match data', () {
      // Data with matches beyond the reach of the single-slot fast encoder:
      // a repeating 300-byte pattern separated by unique noise so the most
      // recent hash slot is usually a poor/short match; HC's chain finds the
      // longer earlier ones.
      final rnd = Random(5);
      final pattern =
          Uint8List.fromList(List.generate(300, (_) => rnd.nextInt(256)));
      final buf = <int>[];
      for (int i = 0; i < 40; i++) {
        buf.addAll(pattern);
        buf.addAll(List.generate(20, (_) => rnd.nextInt(256)));
      }
      final data = Uint8List.fromList(buf);

      final fast = _frameBodyLen(data, hc: false);
      final hc = _frameBodyLen(data, hc: true);
      expect(hc, lessThan(fast),
          reason: 'HC ($hc B) should beat fast LZ4 ($fast B)');
      // And it must still decode correctly.
      expect(_roundTripHC(data), equals(data));
    });

    test('short inputs (< min match window) round-trip', () {
      for (final len in [1, 3, 4, 5, 8]) {
        final d = Uint8List.fromList(List.generate(len, (i) => i + 1));
        expect(_roundTripHC(d), equals(d), reason: 'len=$len');
      }
    });
  });

  group('readLZ4Frame errors', () {
    test('too few bytes for the header', () {
      expect(() => readLZ4Frame(Uint8List(10), 0), throwsA(isA<Exception>()));
    });

    test('unsupported method byte', () {
      final f = _validFrame()..[16] = 0x99;
      expect(() => readLZ4Frame(f, 0), throwsA(isA<Exception>()));
    });

    test('truncated frame data', () {
      final f = _validFrame();
      expect(() => readLZ4Frame(f.sublist(0, f.length - 3), 0),
          throwsA(isA<Exception>()));
    });

    test('checksum mismatch on corrupted data', () {
      final f = _validFrame();
      f[f.length - 1] ^= 0xFF; // corrupt a compressed-data byte
      expect(() => readLZ4Frame(f, 0), throwsA(isA<Exception>()));
    });
  });
}
