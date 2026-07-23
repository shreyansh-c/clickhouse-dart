import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:clickhouse/src/protocol/compression.dart';

Uint8List _payload() {
  final s = 'The quick brown fox jumps over the lazy dog. ' * 30;
  return Uint8List.fromList(s.codeUnits);
}

void main() {
  group('writeCompressedFrame / readCompressedFrame', () {
    test('LZ4 round-trip preserves payload', () {
      final src = _payload();
      final out = <int>[];
      writeCompressedFrame(CompressionMethod.lz4, src, out);
      final (decompressed, consumed) =
          readCompressedFrame(Uint8List.fromList(out), 0);
      expect(consumed, equals(out.length));
      expect(decompressed, equals(src));
    });

    test('GZIP round-trip preserves payload', () {
      final src = _payload();
      final out = <int>[];
      writeCompressedFrame(CompressionMethod.gzip, src, out);
      final (decompressed, _) =
          readCompressedFrame(Uint8List.fromList(out), 0);
      expect(decompressed, equals(src));
    });

    test('Deflate round-trip preserves payload', () {
      final src = _payload();
      final out = <int>[];
      writeCompressedFrame(CompressionMethod.deflate, src, out);
      final (decompressed, _) =
          readCompressedFrame(Uint8List.fromList(out), 0);
      expect(decompressed, equals(src));
    });

    test('ZSTD round-trips using the built-in codec (no registration)', () {
      final src = _payload();
      final out = <int>[];
      writeCompressedFrame(CompressionMethod.zstd, src, out);
      final (decompressed, _) =
          readCompressedFrame(Uint8List.fromList(out), 0);
      expect(decompressed, equals(src));
    });

    test('Brotli without registered codec throws', () {
      final src = _payload();
      expect(
        () => writeCompressedFrame(CompressionMethod.brotli, src, <int>[]),
        throwsStateError,
      );
    });

    test('checksum mismatch throws', () {
      final src = _payload();
      final out = <int>[];
      writeCompressedFrame(CompressionMethod.lz4, src, out);
      // Flip a byte in the compressed body to break the CityHash128.
      out[20] ^= 0xFF;
      expect(
        () => readCompressedFrame(Uint8List.fromList(out), 0),
        throwsA(isA<Exception>()),
      );
    });

    test('unsupported method byte throws', () {
      final src = _payload();
      final out = <int>[];
      writeCompressedFrame(CompressionMethod.lz4, src, out);
      // Replace the method byte with an unknown value.
      final bytes = Uint8List.fromList(out);
      bytes[16] = 0x7F;
      expect(
        () => readCompressedFrame(bytes, 0),
        throwsA(isA<Exception>()),
      );
    });

    test('registered codec is used for ZSTD', () {
      final src = _payload();
      final identity = _IdentityCodec();
      registerCodec(CompressionMethod.zstd, identity);
      final out = <int>[];
      writeCompressedFrame(CompressionMethod.zstd, src, out);
      final (decompressed, _) =
          readCompressedFrame(Uint8List.fromList(out), 0);
      expect(decompressed, equals(src));
    });
  });

  group('method wire bytes', () {
    test('match ClickHouse spec', () {
      expect(CompressionMethod.lz4.wireByte, equals(0x82));
      expect(CompressionMethod.zstd.wireByte, equals(0x90));
      expect(CompressionMethod.gzip.wireByte, equals(0x95));
      expect(CompressionMethod.deflate.wireByte, equals(0x96));
      expect(CompressionMethod.brotli.wireByte, equals(0x97));
    });
  });
}

class _IdentityCodec implements Codec {
  @override
  Uint8List compress(Uint8List data) => Uint8List.fromList(data);

  @override
  Uint8List decompress(Uint8List data, int expectedSize) =>
      Uint8List.fromList(data);
}
