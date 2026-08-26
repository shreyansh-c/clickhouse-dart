// Unit tests for protocol-level primitives: constants, Float32/64 buffer+reader
// round-trips, TableColumns decode, and raw-deflate framing.
import 'dart:typed_data';

import 'package:clickhouse/src/protocol/buffer.dart';
import 'package:clickhouse/src/protocol/city_hash.dart';
import 'package:clickhouse/src/protocol/compression.dart';
import 'package:clickhouse/src/protocol/constants.dart';
import 'package:clickhouse/src/protocol/query.dart';
import 'package:clickhouse/src/protocol/reader.dart';
import 'package:clickhouse/src/protocol/table_columns.dart';
import 'package:test/test.dart';

void main() {
  group('constants', () {
    test('required protocol constants are present', () {
      expect(dbmsMinProtocolVersionWithIncrementalProfileEvents, equals(54451));
      expect(clientQueryNone, equals(0));
      expect(clientQuerySecondary, equals(2));
      expect(compressEnable, equals(1));
      expect(compressDisable, equals(0));
      expect(serverTreeReadTaskRequest, equals(15));
    });
  });

  group('Float32 / Float64 primitives', () {
    test('Float32 round-trips (incl. infinity)', () async {
      final buf = ClickHouseBuffer()
        ..writeFloat32(3.5)
        ..writeFloat32(-7.25)
        ..writeFloat32(double.infinity);
      final r = ClickHouseReader.fromBytes(buf.bytes);
      expect(await r.readFloat32(), closeTo(3.5, 1e-6));
      expect(await r.readFloat32(), closeTo(-7.25, 1e-6));
      expect(await r.readFloat32(), equals(double.infinity));
    });

    test('Float64 round-trips (incl. -infinity, NaN)', () async {
      final buf = ClickHouseBuffer()
        ..writeFloat64(1.234567890123)
        ..writeFloat64(double.negativeInfinity)
        ..writeFloat64(double.nan);
      final r = ClickHouseReader.fromBytes(buf.bytes);
      expect(await r.readFloat64(), closeTo(1.234567890123, 1e-12));
      expect(await r.readFloat64(), equals(double.negativeInfinity));
      expect((await r.readFloat64()).isNaN, isTrue);
    });
  });

  group('TableColumns', () {
    test('decodes two strings from the wire', () async {
      final buf = ClickHouseBuffer()
        ..writeString('default.users')
        ..writeString('id UInt32, name String');
      final tc = await decodeTableColumns(ClickHouseReader.fromBytes(buf.bytes));
      expect(tc.first, equals('default.users'));
      expect(tc.second, equals('id UInt32, name String'));
    });
  });

  group('compression framing', () {
    test('Deflate uses raw mode (RFC 1951) and round-trips', () {
      final src = Uint8List.fromList(
          ('The quick brown fox jumps over the lazy dog. ' * 30).codeUnits);
      final out = <int>[];
      writeCompressedFrame(CompressionMethod.deflate, src, out);
      final (dec, _) = readCompressedFrame(Uint8List.fromList(out), 0);
      expect(dec, equals(src));
    });
  });

  group('server-side query parameters (field dump)', () {
    // Encode a ClientQuery with one parameter and return the raw bytes as a
    // Latin-1 string so the length-prefixed field dump is searchable.
    String encodedParams(Map<String, String> params) {
      final buf = ClickHouseBuffer();
      encodeQuery(
        buf: buf,
        queryId: '',
        body: 'SELECT {p:String}',
        revision: dbmsMinProtocolVersionWithParameters,
        parameters: params,
      );
      return String.fromCharCodes(buf.bytes);
    }

    test('escapes both backslashes and single quotes (backslash first)', () {
      // Regression for the field-dump escaper: a value with a backslash must
      // survive the server's quoted-string reader (mirrors clickhouse-go's
      // fieldDumpEscaper). Escaping only quotes would leave a bare `\` that the
      // server reads as the start of an escape sequence.
      final out = encodedParams({'p': r"a\b'c"});
      expect(out, contains(r"'a\\b\'c'"));
    });

    test('a plain value is wrapped in single quotes unchanged', () {
      expect(encodedParams({'p': 'hello'}), contains("'hello'"));
    });
  });

  group('CityHash128', () {
    // Correctness is validated end-to-end by the compression round-trips (the
    // server rejects a wrong checksum). These lock determinism + length and
    // guard against regressions.
    test('is deterministic and 128-bit (two 64-bit words)', () {
      final data = Uint8List.fromList(
          List.generate(1000, (i) => (i * 7 + 3) & 0xFF));
      final a = cityHash128(data);
      final b = cityHash128(data);
      expect(a.length, equals(2));
      expect(a, equals(b));
    });

    test('differs for different inputs', () {
      final h1 = cityHash128(Uint8List.fromList('clickhouse'.codeUnits));
      final h2 = cityHash128(Uint8List.fromList('clickhousf'.codeUnits));
      expect(h1, isNot(equals(h2)));
    });

    test('matches fixed regression anchors', () {
      // Anchors captured from this implementation; correctness is separately
      // proven by the compression round-trips (the server verifies the frame
      // checksum). These guard against silent hashing regressions.
      Uint8List b(String s) => Uint8List.fromList(s.codeUnits);
      expect(cityHash128(b('')),
          equals([4463240938071824939, 4374473821787594281]));
      expect(cityHash128(b('clickhouse')),
          equals([8919992649167364623, -9043948614455144161]));
      expect(cityHash128(b('The quick brown fox')),
          equals([-459373247032607168, -1975221419206235350]));
    });
  });
}
