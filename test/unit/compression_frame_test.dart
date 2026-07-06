// Frame-level compression coverage: gzip/deflate round-trips, codec registry
// (lookupCodec / registerCodec), and the missing-codec / short-header errors.
import 'dart:typed_data';

import 'package:clickhouse_dart/src/protocol/compression.dart';
import 'package:test/test.dart';

// A trivial pass-through codec so ZSTD/Brotli paths can be exercised without
// a real native implementation.
class _IdentityCodec implements Codec {
  @override
  Uint8List compress(Uint8List data) => data;
  @override
  Uint8List decompress(Uint8List data, int uncompressedSize) => data;
}

void main() {
  final data = Uint8List.fromList(List.generate(300, (i) => (i * 7) % 251));

  Uint8List roundTrip(CompressionMethod m) {
    final out = <int>[];
    writeCompressedFrame(m, data, out);
    final (dec, consumed) = readCompressedFrame(Uint8List.fromList(out), 0);
    expect(consumed, equals(out.length));
    return dec;
  }

  test('gzip frame round-trips', () {
    expect(roundTrip(CompressionMethod.gzip), equals(data));
  });

  test('deflate (raw) frame round-trips', () {
    expect(roundTrip(CompressionMethod.deflate), equals(data));
  });

  test('lookupCodec is null when nothing is registered', () {
    expect(lookupCodec(CompressionMethod.brotli), isNull);
  });

  test('writing a ZSTD frame without a codec throws', () {
    expect(() => writeCompressedFrame(CompressionMethod.zstd, data, <int>[]),
        throwsA(isA<StateError>()));
  });

  test('readCompressedFrame rejects a short header', () {
    expect(
        () => readCompressedFrame(Uint8List(10), 0), throwsA(isA<Exception>()));
  });

  // Must run after the "without a codec" tests above (registry is process-global,
  // but each test file runs in its own isolate so this stays contained).
  test('a registered codec drives the ZSTD round-trip', () {
    registerCodec(CompressionMethod.zstd, _IdentityCodec());
    expect(lookupCodec(CompressionMethod.zstd), isNotNull);
    expect(roundTrip(CompressionMethod.zstd), equals(data));
  });
}
