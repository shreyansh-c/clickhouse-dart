// A10: unit tests for the in-package pure-Dart ZSTD codec (zstd.dart).
//
// Two kinds of coverage:
//   * Conformance: decode real frames produced by the `zstd` CLI (embedded as
//     byte vectors) — proving the decoder reads genuine libzstd output.
//   * Round-trip: our encoder → our decoder over varied inputs and sizes.
import 'dart:math';
import 'dart:typed_data';

import 'package:clickhouse/src/protocol/zstd.dart';
import 'package:test/test.dart';

import '_zstd_vectors.dart';

// Real `zstd -9` output for `'the quick brown fox jumps over the lazy dog. ' * 30`.
const _txtLen = 1350;
const _txtFrame = [
  40, 181, 47, 253, 4, 96, 181, 1, 0, 212, 2, 116, 104, 101, 32, 113, 117, 105,
  99, 107, 32, 98, 114, 111, 119, 110, 32, 102, 111, 120, 32, 106, 117, 109,
  112, 115, 32, 111, 118, 101, 114, 32, 116, 104, 101, 32, 108, 97, 122, 121,
  32, 100, 111, 103, 46, 32, 1, 0, 181, 8, 254, 170, 12, 214, 79, 98, 160
];

// Real `zstd -9` output for 100×'A' + 100×'B' + 300×'C'.
const _runsLen = 500;
const _runsFrame = [
  40, 181, 47, 253, 4, 96, 117, 0, 0, 24, 65, 66, 67, 3, 64, 1, 40, 64, 5, 32,
  5, 164, 46, 240, 124, 144, 49
];

Uint8List _roundTrip(Uint8List data) {
  final frame = zstdCompress(data);
  return zstdDecompress(frame, data.length);
}

void _expectEqual(List<int> got, List<int> want) {
  expect(got.length, equals(want.length), reason: 'length');
  for (var i = 0; i < want.length; i++) {
    if (got[i] != want[i]) {
      fail('byte $i: got ${got[i]} want ${want[i]}');
    }
  }
}

void main() {
  group('conformance: decode real zstd-CLI frames', () {
    test('repetitive text (Huffman literals + matches)', () {
      final dec = zstdDecompress(Uint8List.fromList(_txtFrame), _txtLen);
      final expected = Uint8List.fromList(
          List.filled(30, 'the quick brown fox jumps over the lazy dog. ')
              .join()
              .codeUnits);
      _expectEqual(dec, expected);
    });

    test('runs of bytes (RLE-ish literals + long matches)', () {
      final dec = zstdDecompress(Uint8List.fromList(_runsFrame), _runsLen);
      final expected = Uint8List.fromList(
          List.filled(100, 65) + List.filled(100, 66) + List.filled(300, 67));
      _expectEqual(dec, expected);
    });
  });

  group('encoder → decoder round-trip', () {
    test('empty input', () {
      expect(_roundTrip(Uint8List(0)), isEmpty);
    });

    test('single byte', () {
      _expectEqual(_roundTrip(Uint8List.fromList([42])), [42]);
    });

    test('repeated bytes', () {
      final data = Uint8List.fromList(List.filled(1000, 7));
      _expectEqual(_roundTrip(data), data);
    });

    test('text', () {
      final data = Uint8List.fromList(
          ('the quick brown fox ' * 50).codeUnits);
      _expectEqual(_roundTrip(data), data);
    });

    test('random binary', () {
      final rnd = Random(13);
      final data =
          Uint8List.fromList(List.generate(4000, (_) => rnd.nextInt(256)));
      _expectEqual(_roundTrip(data), data);
    });

    test('a large payload spanning multiple blocks', () {
      // > 128 KiB so the encoder emits several blocks.
      final data =
          Uint8List.fromList(List.generate(300000, (i) => (i ~/ 5) % 240));
      _expectEqual(_roundTrip(data), data);
    });

    test('varied sizes', () {
      final rnd = Random(1);
      for (final n in [2, 3, 15, 64, 255, 256, 1023, 1024, 65535, 65536]) {
        final data =
            Uint8List.fromList(List.generate(n, (_) => rnd.nextInt(256)));
        _expectEqual(_roundTrip(data), data);
      }
    });
  });

  // Real `zstd`-CLI frames covering varied decode branches (RLE literals/blocks,
  // raw & compressed literal size-formats, 1-/4-stream Huffman, FSE sequence
  // tables). Each must decode to its original input.
  group('conformance corpus (embedded real frames)', () {
    for (final v in zstdVectors) {
      test('decodes ${v.name} (${v.raw.length} B)', () {
        final dec = zstdDecompress(v.frame, v.raw.length);
        _expectEqual(dec, v.raw);
      });
      test('re-encodes ${v.name} and round-trips through our decoder', () {
        _expectEqual(_roundTrip(v.raw), v.raw);
      });
    }
  });

  // A large repetitive input (>128 KiB) → the server-style encoding path:
  // multiple blocks, 4-stream Huffman, FSE-compressed sequence tables, and
  // TREELESS literals (later blocks reuse the first block's Huffman table). The
  // raw is regenerated in Dart so only the small compressed frame is embedded.
  test('decodes a large multi-block frame with treeless literals', () {
    const phrase = 'the quick brown fox jumps over the lazy dog. ';
    final raw = Uint8List.fromList((phrase * 8000).codeUnits);
    const frame = [
      40, 181, 47, 253, 4, 96, 188, 1, 0, 212, 2, 116, 104, 101, 32, 113, 117,
      105, 99, 107, 32, 98, 114, 111, 119, 110, 32, 102, 111, 120, 32, 106, 117,
      109, 112, 115, 32, 111, 118, 101, 114, 32, 116, 104, 101, 32, 108, 97,
      122, 121, 32, 100, 111, 103, 46, 32, 1, 0, 133, 254, 135, 185, 42, 3, 68,
      0, 0, 8, 104, 1, 0, 252, 223, 3, 33, 68, 0, 0, 8, 32, 1, 0, 252, 223, 3,
      33, 68, 0, 0, 8, 97, 1, 0, 252, 223, 3, 33, 68, 0, 0, 8, 121, 1, 0, 252,
      223, 3, 33, 68, 0, 0, 8, 100, 1, 0, 252, 223, 3, 33, 68, 0, 0, 8, 103, 1,
      0, 252, 223, 3, 33, 68, 0, 0, 8, 32, 1, 0, 252, 223, 3, 33, 68, 0, 0, 8,
      104, 1, 0, 252, 223, 3, 33, 68, 0, 0, 8, 32, 1, 0, 252, 223, 3, 33, 68, 0,
      0, 8, 117, 1, 0, 252, 223, 3, 33, 68, 0, 0, 8, 99, 1, 0, 252, 223, 3, 33,
      68, 0, 0, 8, 32, 1, 0, 252, 223, 3, 33, 77, 0, 0, 8, 114, 1, 0, 60, 254,
      57, 16, 2, 10, 213, 10, 118
    ];
    final dec = zstdDecompress(Uint8List.fromList(frame), raw.length);
    _expectEqual(dec, raw);
  });

  group('errors', () {
    test('a frame with a bad magic number throws', () {
      expect(() => zstdDecompress(Uint8List.fromList([0, 1, 2, 3, 4])),
          throwsA(isA<Exception>()));
    });

    test('a truncated frame throws', () {
      expect(() => zstdDecompress(Uint8List.fromList([40, 181])),
          throwsA(isA<Exception>()));
    });

    test('an RLE block decodes to a repeated byte', () {
      // magic + fhd(single-segment,fcs=0) + content-size(50) + block header
      // (last=1, type=1 RLE, size=50) + the repeated byte.
      const size = 50;
      final header = 1 | (1 << 1) | (size << 3);
      final frame = Uint8List.fromList([
        0x28, 0xB5, 0x2F, 0xFD,
        0x20, // single segment, fcsFlag 0
        size, // content size
        header & 0xFF, (header >> 8) & 0xFF, (header >> 16) & 0xFF,
        0x41, // 'A'
      ]);
      final dec = zstdDecompress(frame, size);
      expect(dec, equals(Uint8List.fromList(List.filled(size, 0x41))));
    });

    test('a bitstream with a zero final byte throws', () {
      // Compressed block whose sequence bitstream ends in 0x00 (no padding
      // marker) — the backward bit reader must reject it.
      // magic + fhd + csize(4) + block header(compressed,size=4) +
      // literals(raw,0) + nbSeq(1) + modes(0) + bitstream[0x00].
      final header = 0 | (2 << 1) | (4 << 3); // not last, compressed, size 4
      final frame = Uint8List.fromList([
        0x28, 0xB5, 0x2F, 0xFD, 0x20, 4,
        header & 0xFF, (header >> 8) & 0xFF, (header >> 16) & 0xFF,
        0x00, // literals header: raw, sizeFormat 0, regen 0
        0x01, // nbSeq = 1
        0x00, // symbol modes (all predefined)
        0x00, // bitstream final byte = 0 → invalid
      ]);
      expect(() => zstdDecompress(frame), throwsA(isA<Exception>()));
    });

    test('a reserved block type throws', () {
      // magic + fhd(single-segment, fcsFlag=0) + content-size(0) + block header
      // with block type 3 (reserved).
      final blockHeader = 1 | (3 << 1) | (0 << 3); // last=1, type=3, size=0
      final frame = Uint8List.fromList([
        0x28, 0xB5, 0x2F, 0xFD, // magic
        0x20, // fhd: single_segment=1, fcsFlag=0
        0x00, // content size = 0
        blockHeader & 0xFF, (blockHeader >> 8) & 0xFF, (blockHeader >> 16) & 0xFF,
      ]);
      expect(() => zstdDecompress(frame), throwsA(isA<Exception>()));
    });
  });
}
