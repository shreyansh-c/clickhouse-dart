// Frame-level compression coverage: gzip/deflate round-trips, codec registry
// (lookupCodec / registerCodec), and the missing-codec / short-header errors.
import 'dart:typed_data';

import 'package:clickhouse/src/protocol/compression.dart';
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

  // A5: a large payload split into <= maxBuf chunks — each its own frame —
  // reassembles to the original when the frames are read back-to-back. This is
  // exactly what the server does with a multi-frame ClientData packet.
  test('bytes split across multiple frames reassemble to the original', () {
    final big = Uint8List.fromList(List.generate(5000, (i) => (i * 13) % 251));
    const maxBuf = 1024;
    final wire = <int>[];
    for (var off = 0; off < big.length; off += maxBuf) {
      final end = (off + maxBuf).clamp(0, big.length);
      writeCompressedFrame(
          CompressionMethod.lz4, Uint8List.sublistView(big, off, end), wire);
    }
    // Read every frame in sequence and concatenate.
    final wireBytes = Uint8List.fromList(wire);
    final reassembled = <int>[];
    var offset = 0;
    var frames = 0;
    while (offset < wireBytes.length) {
      final (dec, consumed) = readCompressedFrame(wireBytes, offset);
      reassembled.addAll(dec);
      offset += consumed;
      frames++;
    }
    expect(frames, greaterThan(1), reason: 'payload should span several frames');
    expect(reassembled, equals(big));
  });

  test('deflate (raw) frame round-trips', () {
    expect(roundTrip(CompressionMethod.deflate), equals(data));
  });

  test('lookupCodec is null when nothing is registered', () {
    expect(lookupCodec(CompressionMethod.brotli), isNull);
  });

  // A10: ZSTD is built in — a frame round-trips with no registered codec.
  test('ZSTD frame round-trips using the built-in codec', () {
    expect(roundTrip(CompressionMethod.zstd), equals(data));
  });

  test('writing a Brotli frame without a codec still throws', () {
    expect(() => writeCompressedFrame(CompressionMethod.brotli, data, <int>[]),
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
