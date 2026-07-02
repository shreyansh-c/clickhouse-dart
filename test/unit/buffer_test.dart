import 'package:clickhouse_dart/src/protocol/buffer.dart';
import 'package:test/test.dart';

void main() {
  late ClickHouseBuffer buf;

  setUp(() => buf = ClickHouseBuffer());

  // ── writeByte ─────────────────────────────────────────────────────────────

  group('writeByte', () {
    test('writes a single byte', () {
      buf.writeByte(0x42);
      expect(buf.bytes, equals([0x42]));
    });

    test('masks to 8 bits', () {
      buf.writeByte(0x1FF); // 511 → 0xFF
      expect(buf.bytes, equals([0xFF]));
    });

    test('accumulates multiple bytes', () {
      buf.writeByte(1);
      buf.writeByte(2);
      buf.writeByte(3);
      expect(buf.bytes, equals([1, 2, 3]));
    });
  });

  // ── writeBool ─────────────────────────────────────────────────────────────

  group('writeBool', () {
    test('true encodes as 1', () {
      buf.writeBool(true);
      expect(buf.bytes, equals([1]));
    });

    test('false encodes as 0', () {
      buf.writeBool(false);
      expect(buf.bytes, equals([0]));
    });
  });

  // ── writeUVarInt ──────────────────────────────────────────────────────────

  group('writeUVarInt', () {
    test('zero', () {
      buf.writeUVarInt(0);
      expect(buf.bytes, equals([0x00]));
    });

    test('single-byte values (< 128)', () {
      buf.writeUVarInt(1);
      expect(buf.bytes, equals([0x01]));

      buf.reset();
      buf.writeUVarInt(127);
      expect(buf.bytes, equals([0x7F]));
    });

    test('two-byte boundary (128)', () {
      buf.writeUVarInt(128);
      // 128 = 0x80 → needs continuation: [0x80, 0x01]
      expect(buf.bytes, equals([0x80, 0x01]));
    });

    test('300 encodes as two bytes', () {
      buf.writeUVarInt(300);
      // 300 = 0b100101100 → low7 = 0b0101100 = 0x2C | 0x80 = 0xAC, high7 = 0b10 = 0x02
      expect(buf.bytes, equals([0xAC, 0x02]));
    });

    test('large value (16384 = 2^14)', () {
      buf.writeUVarInt(16384);
      // 3 bytes: [0x80, 0x80, 0x01]
      expect(buf.bytes, equals([0x80, 0x80, 0x01]));
    });

    test('encodes 2097151 (max 3-byte uvarint)', () {
      buf.writeUVarInt(2097151);
      expect(buf.bytes, equals([0xFF, 0xFF, 0x7F]));
    });
  });

  // ── writeString ───────────────────────────────────────────────────────────

  group('writeString', () {
    test('empty string', () {
      buf.writeString('');
      expect(buf.bytes, equals([0x00])); // varint(0)
    });

    test('ASCII string', () {
      buf.writeString('hi');
      // varint(2) + 'h' + 'i'
      expect(buf.bytes, equals([0x02, 0x68, 0x69]));
    });

    test('unicode string encodes as UTF-8', () {
      buf.writeString('é'); // U+00E9 → 0xC3, 0xA9 in UTF-8
      expect(buf.bytes, equals([0x02, 0xC3, 0xA9]));
    });

    test('length prefix matches byte count not char count', () {
      const s = '日本'; // 2 chars, 6 UTF-8 bytes
      buf.writeString(s);
      expect(buf.bytes[0], equals(6)); // varint(6)
      expect(buf.bytes.length, equals(7)); // 1 length byte + 6 data bytes
    });
  });

  // ── writeInt32 ────────────────────────────────────────────────────────────

  group('writeInt32', () {
    test('zero', () {
      buf.writeInt32(0);
      expect(buf.bytes, equals([0, 0, 0, 0]));
    });

    test('positive value little-endian', () {
      buf.writeInt32(1);
      expect(buf.bytes, equals([0x01, 0x00, 0x00, 0x00]));
    });

    test('0x01020304 in little-endian order', () {
      buf.writeInt32(0x01020304);
      expect(buf.bytes, equals([0x04, 0x03, 0x02, 0x01]));
    });

    test('negative value (-1 = 0xFFFFFFFF)', () {
      buf.writeInt32(-1);
      expect(buf.bytes, equals([0xFF, 0xFF, 0xFF, 0xFF]));
    });
  });

  // ── writeInt64 ────────────────────────────────────────────────────────────

  group('writeInt64', () {
    test('zero', () {
      buf.writeInt64(0);
      expect(buf.bytes, equals([0, 0, 0, 0, 0, 0, 0, 0]));
    });

    test('1 little-endian', () {
      buf.writeInt64(1);
      expect(buf.bytes, equals([1, 0, 0, 0, 0, 0, 0, 0]));
    });

    test('0x0102030405060708', () {
      buf.writeInt64(0x0102030405060708);
      expect(buf.bytes, equals([0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01]));
    });

    test('negative value (-1)', () {
      buf.writeInt64(-1);
      expect(buf.bytes, equals([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]));
    });
  });

  // ── writeRaw ──────────────────────────────────────────────────────────────

  group('writeRaw', () {
    test('copies bytes verbatim', () {
      buf.writeRaw([0xDE, 0xAD, 0xBE, 0xEF]);
      expect(buf.bytes, equals([0xDE, 0xAD, 0xBE, 0xEF]));
    });

    test('empty raw is a no-op', () {
      buf.writeRaw([]);
      expect(buf.bytes, isEmpty);
    });
  });

  // ── length / reset ────────────────────────────────────────────────────────

  group('length and reset', () {
    test('length tracks bytes written', () {
      expect(buf.length, equals(0));
      buf.writeByte(1);
      buf.writeByte(2);
      expect(buf.length, equals(2));
    });

    test('reset clears all bytes', () {
      buf.writeByte(0xFF);
      buf.writeInt32(42);
      buf.reset();
      expect(buf.length, equals(0));
      expect(buf.bytes, isEmpty);
    });

    test('can write again after reset', () {
      buf.writeByte(1);
      buf.reset();
      buf.writeByte(2);
      expect(buf.bytes, equals([2]));
    });
  });

  // ── round-trip: buffer writes / reader reads ───────────────────────────────
  // These verify the encoding by decoding the raw bytes manually.

  group('cross-checks', () {
    test('writeUVarInt values round-trip with manual LEB128 decode', () {
      for (final n in [0, 1, 127, 128, 255, 300, 16383, 16384, 2097151]) {
        buf.reset();
        buf.writeUVarInt(n);
        // Decode manually
        int result = 0;
        int shift = 0;
        for (final b in buf.bytes) {
          result |= (b & 0x7F) << shift;
          shift += 7;
          if (b & 0x80 == 0) break;
        }
        expect(result, equals(n), reason: 'failed for n=$n');
      }
    });

    test('writeInt32 and writeInt64 produce correct byte counts', () {
      buf.writeInt32(0);
      expect(buf.length, equals(4));
      buf.reset();
      buf.writeInt64(0);
      expect(buf.length, equals(8));
    });
  });
}
