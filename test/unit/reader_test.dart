import 'dart:async';
import 'dart:typed_data';

import 'package:clickhouse_dart/src/protocol/reader.dart';
import 'package:test/test.dart';

// Helper: build a ClickHouseReader from raw bytes synchronously.
ClickHouseReader readerFrom(List<int> bytes) =>
    ClickHouseReader.fromBytes(Uint8List.fromList(bytes));

// Helper: build a reader backed by a stream that delivers chunks one at a time.
ClickHouseReader readerFromChunks(List<List<int>> chunks) {
  final controller = StreamController<List<int>>();
  final reader = ClickHouseReader(controller.stream);
  for (final chunk in chunks) {
    controller.add(chunk);
  }
  controller.close();
  return reader;
}

void main() {
  // ── readByte ───────────────────────────────────────────────────────────────

  group('readByte', () {
    test('reads a single byte', () async {
      final r = readerFrom([0x42]);
      expect(await r.readByte(), equals(0x42));
    });

    test('reads bytes in order', () async {
      final r = readerFrom([1, 2, 3]);
      expect(await r.readByte(), equals(1));
      expect(await r.readByte(), equals(2));
      expect(await r.readByte(), equals(3));
    });

    test('throws on exhausted buffer', () async {
      final r = readerFrom([0x01]);
      await r.readByte();
      expect(r.readByte(), throwsA(isA<SocketClosedException>()));
    });
  });

  // ── readBytes ──────────────────────────────────────────────────────────────

  group('readBytes', () {
    test('reads zero bytes returns empty', () async {
      final r = readerFrom([]);
      final b = await r.readBytes(0);
      expect(b, isEmpty);
    });

    test('reads exact count', () async {
      final r = readerFrom([0xDE, 0xAD, 0xBE, 0xEF]);
      final b = await r.readBytes(4);
      expect(b, equals([0xDE, 0xAD, 0xBE, 0xEF]));
    });

    test('reads across chunk boundaries', () async {
      final r = readerFromChunks([[0x01, 0x02], [0x03, 0x04]]);
      final b = await r.readBytes(4);
      expect(b, equals([0x01, 0x02, 0x03, 0x04]));
    });

    test('partial reads advance cursor correctly', () async {
      final r = readerFrom([1, 2, 3, 4, 5]);
      expect(await r.readBytes(2), equals([1, 2]));
      expect(await r.readBytes(3), equals([3, 4, 5]));
    });

    test('throws on insufficient data', () async {
      final r = readerFrom([0x01, 0x02]);
      expect(r.readBytes(5), throwsA(isA<SocketClosedException>()));
    });
  });

  // ── readUVarInt ────────────────────────────────────────────────────────────

  group('readUVarInt', () {
    test('zero', () async {
      expect(await readerFrom([0x00]).readUVarInt(), equals(0));
    });

    test('single byte (< 128)', () async {
      expect(await readerFrom([0x01]).readUVarInt(), equals(1));
      expect(await readerFrom([0x7F]).readUVarInt(), equals(127));
    });

    test('two bytes (128)', () async {
      expect(await readerFrom([0x80, 0x01]).readUVarInt(), equals(128));
    });

    test('300', () async {
      expect(await readerFrom([0xAC, 0x02]).readUVarInt(), equals(300));
    });

    test('16384 (3 bytes)', () async {
      expect(await readerFrom([0x80, 0x80, 0x01]).readUVarInt(), equals(16384));
    });

    test('2097151 (max 3-byte value)', () async {
      expect(await readerFrom([0xFF, 0xFF, 0x7F]).readUVarInt(), equals(2097151));
    });

    test('reads multiple varints in sequence', () async {
      final r = readerFrom([0x01, 0x7F, 0x80, 0x01]);
      expect(await r.readUVarInt(), equals(1));
      expect(await r.readUVarInt(), equals(127));
      expect(await r.readUVarInt(), equals(128));
    });

    test('waits for stream data across chunk boundaries', () async {
      // varint 300 split across two chunks: [0xAC] then [0x02]
      final r = readerFromChunks([[0xAC], [0x02]]);
      expect(await r.readUVarInt(), equals(300));
    });
  });

  // ── readString ─────────────────────────────────────────────────────────────

  group('readString', () {
    test('empty string', () async {
      expect(await readerFrom([0x00]).readString(), equals(''));
    });

    test('ASCII string', () async {
      final r = readerFrom([0x02, 0x68, 0x69]); // varint(2) + "hi"
      expect(await r.readString(), equals('hi'));
    });

    test('unicode string', () async {
      // "é" = varint(2) + [0xC3, 0xA9]
      final r = readerFrom([0x02, 0xC3, 0xA9]);
      expect(await r.readString(), equals('é'));
    });

    test('reads two strings in sequence', () async {
      // "ab" then "cd"
      final r = readerFrom([0x02, 0x61, 0x62, 0x02, 0x63, 0x64]);
      expect(await r.readString(), equals('ab'));
      expect(await r.readString(), equals('cd'));
    });
  });

  // ── readBool ───────────────────────────────────────────────────────────────

  group('readBool', () {
    test('0 → false', () async {
      expect(await readerFrom([0x00]).readBool(), isFalse);
    });

    test('1 → true', () async {
      expect(await readerFrom([0x01]).readBool(), isTrue);
    });

    test('non-zero → true', () async {
      expect(await readerFrom([0xFF]).readBool(), isTrue);
    });
  });

  // ── readInt32 ─────────────────────────────────────────────────────────────

  group('readInt32', () {
    test('zero', () async {
      expect(await readerFrom([0, 0, 0, 0]).readInt32(), equals(0));
    });

    test('1 little-endian', () async {
      expect(await readerFrom([0x01, 0x00, 0x00, 0x00]).readInt32(), equals(1));
    });

    test('0x01020304 little-endian', () async {
      expect(
        await readerFrom([0x04, 0x03, 0x02, 0x01]).readInt32(),
        equals(0x01020304),
      );
    });

    test('-1 (all 0xFF)', () async {
      expect(await readerFrom([0xFF, 0xFF, 0xFF, 0xFF]).readInt32(), equals(-1));
    });
  });

  // ── readInt64 ─────────────────────────────────────────────────────────────

  group('readInt64', () {
    test('zero', () async {
      expect(await readerFrom([0, 0, 0, 0, 0, 0, 0, 0]).readInt64(), equals(0));
    });

    test('1 little-endian', () async {
      expect(
        await readerFrom([1, 0, 0, 0, 0, 0, 0, 0]).readInt64(),
        equals(1),
      );
    });

    test('0x0102030405060708', () async {
      expect(
        await readerFrom([0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01]).readInt64(),
        equals(0x0102030405060708),
      );
    });

    test('-1', () async {
      expect(
        await readerFrom([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]).readInt64(),
        equals(-1),
      );
    });
  });

  // ── readUInt32 ────────────────────────────────────────────────────────────

  group('readUInt32', () {
    test('zero', () async {
      expect(await readerFrom([0, 0, 0, 0]).readUInt32(), equals(0));
    });

    test('max UInt32 (0xFFFFFFFF)', () async {
      expect(
        await readerFrom([0xFF, 0xFF, 0xFF, 0xFF]).readUInt32(),
        equals(0xFFFFFFFF),
      );
    });
  });

  // ── readUInt64 ────────────────────────────────────────────────────────────

  group('readUInt64', () {
    test('zero', () async {
      expect(await readerFrom([0, 0, 0, 0, 0, 0, 0, 0]).readUInt64(), equals(0));
    });

    test('large positive value', () async {
      // 0x7FFFFFFFFFFFFFFF = max signed int64
      final bytes = [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x7F];
      expect(await readerFrom(bytes).readUInt64(), equals(0x7FFFFFFFFFFFFFFF));
    });
  });

  // ── stream-backed reader ──────────────────────────────────────────────────

  group('stream-backed reader', () {
    test('waits for data to arrive', () async {
      final controller = StreamController<List<int>>();
      final reader = ClickHouseReader(controller.stream);

      // Start reading before data arrives
      final future = reader.readByte();

      // Deliver data asynchronously
      Future.microtask(() => controller.add([0x55]));

      expect(await future, equals(0x55));
      await controller.close();
    });

    test('reads across multiple chunks', () async {
      final r = readerFromChunks([[0x01], [0x02], [0x03]]);
      expect(await r.readByte(), equals(1));
      expect(await r.readByte(), equals(2));
      expect(await r.readByte(), equals(3));
    });

    test('throws SocketClosedException when stream closes early', () async {
      final controller = StreamController<List<int>>();
      final reader = ClickHouseReader(controller.stream);
      await controller.close(); // close without sending data
      expect(reader.readByte(), throwsA(isA<SocketClosedException>()));
    });
  });

  // ── buffer + reader round-trips ───────────────────────────────────────────

  group('buffer→reader round-trips', () {
    // Import buffer here to test encoding/decoding symmetry.
    test('UVarInt survives buffer→reader round-trip', () async {
      // Manually verify known encodings match decoder
      final cases = {
        0: [0x00],
        1: [0x01],
        127: [0x7F],
        128: [0x80, 0x01],
        300: [0xAC, 0x02],
        16384: [0x80, 0x80, 0x01],
        2097151: [0xFF, 0xFF, 0x7F],
      };
      for (final entry in cases.entries) {
        final r = readerFrom(entry.value);
        expect(await r.readUVarInt(), equals(entry.key),
            reason: 'failed for value=${entry.key}');
      }
    });

    test('Int32 round-trip', () async {
      for (final v in [-1, 0, 1, 0x01020304, -2147483648, 2147483647]) {
        final r = readerFrom([
          v & 0xFF,
          (v >> 8) & 0xFF,
          (v >> 16) & 0xFF,
          (v >> 24) & 0xFF,
        ]);
        expect(await r.readInt32(), equals(v), reason: 'failed for v=$v');
      }
    });
  });
}
