// LZ4 frame write/read round-trips + readLZ4Frame error branches.
import 'dart:math';
import 'dart:typed_data';

import 'package:clickhouse_dart/src/protocol/lz4.dart';
import 'package:test/test.dart';

Uint8List _roundTrip(Uint8List data) {
  final out = <int>[];
  writeLZ4Frame(data, out);
  final (dec, consumed) = readLZ4Frame(Uint8List.fromList(out), 0);
  expect(consumed, equals(out.length));
  return dec;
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
