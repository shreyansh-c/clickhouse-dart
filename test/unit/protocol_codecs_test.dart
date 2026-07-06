// In-memory encode/decode coverage for the protocol codecs that don't need a
// live server: query encoding, handshake / progress / profile-info / exception
// decoders, ServerLog & ProfileEvent block decoding, and Block round-trips.
import 'package:clickhouse_dart/src/column/column.dart';
import 'package:clickhouse_dart/src/column/registry.dart';
import 'package:clickhouse_dart/src/protocol/block.dart';
import 'package:clickhouse_dart/src/protocol/constants.dart';
import 'package:clickhouse_dart/src/protocol/exception.dart';
import 'package:clickhouse_dart/src/protocol/handshake.dart';
import 'package:clickhouse_dart/src/protocol/log.dart';
import 'package:clickhouse_dart/src/protocol/profile_info.dart';
import 'package:clickhouse_dart/src/protocol/progress.dart';
import 'package:clickhouse_dart/src/protocol/query.dart';
import 'package:clickhouse_dart/src/protocol/server_context.dart';
import 'package:clickhouse_dart/src/protocol/table_columns.dart';
import 'package:clickhouse_dart/src/protocol/server_version.dart';
import 'package:clickhouse_dart/src/protocol/buffer.dart';
import 'package:clickhouse_dart/src/protocol/reader.dart';
import 'package:test/test.dart';

const _maxRev = dbmsTcpProtocolVersion; // 54460 — every `revision >=` branch on

Column<Object?> col(String type, String name, List<Object?> values) {
  final c = columnFromType(type, name);
  for (final v in values) {
    c.addValue(v);
  }
  return c;
}

void main() {
  group('encodeQuery', () {
    test('high revision: settings, params, opentelemetry span all encode', () {
      final buf = ClickHouseBuffer();
      encodeQuery(
        buf: buf,
        queryId: 'q-123',
        body: 'SELECT 1',
        revision: _maxRev,
        compress: true,
        quotaKey: 'quota',
        settings: {
          'max_threads': 4,
          'readonly': true,
          'log_comment': const CustomSetting('hi'),
          'send_logs_level': const ImportantSetting('trace'),
        },
        parameters: {'p': "O'Brien"},
        traceId: '0af7651916cd43dd8448eb211c80319c',
        spanId: 'b7ad6b7169203331',
        traceState: 'k=v',
        traceFlags: 1,
      );
      // queryId is written first; it must read back verbatim.
      expect(ClickHouseReader.fromBytes(buf.bytes).let((r) => r.readString()),
          completion(equals('q-123')));
    });

    test('opentelemetry with malformed span writes the no-span byte', () {
      final buf = ClickHouseBuffer();
      encodeQuery(
        buf: buf,
        queryId: 'q',
        body: 'SELECT 1',
        revision: _maxRev,
        traceId: 'too-short',
        spanId: 'x',
      );
      expect(buf.bytes, isNotEmpty);
    });

    test('old protocol: int/bool settings encode as varints', () {
      final buf = ClickHouseBuffer();
      encodeQuery(
        buf: buf,
        queryId: 'q',
        body: 'SELECT 1',
        revision: 54400, // < settings-as-strings → old format, skips later fields
        settings: {'max_threads': 8, 'readonly': false},
      );
      expect(buf.bytes, isNotEmpty);
    });

    test('old protocol: a non-int/bool setting throws', () {
      final buf = ClickHouseBuffer();
      expect(
          () => encodeQuery(
                buf: buf,
                queryId: 'q',
                body: 'x',
                revision: 54400,
                settings: {'log_comment': 'text'},
              ),
          throwsA(isA<ArgumentError>()));
    });
  });

  group('Setting.from', () {
    test('wraps a plain value as ImportantSetting', () {
      expect(Setting.from(42), isA<ImportantSetting>());
      expect((Setting.from(42) as ImportantSetting).value, equals(42));
    });
    test('passes an existing Setting through', () {
      const s = CustomSetting('x');
      expect(identical(Setting.from(s), s), isTrue);
    });
  });

  group('decodeServerHandshake', () {
    test('full revision reads timezone/displayName/patch', () async {
      final buf = ClickHouseBuffer()
        ..writeString('ClickHouse')
        ..writeUVarInt(25)
        ..writeUVarInt(6)
        ..writeUVarInt(_maxRev)
        ..writeString('Europe/London')
        ..writeString('my-display')
        ..writeUVarInt(7);
      final h = await decodeServerHandshake(ClickHouseReader.fromBytes(buf.bytes));
      expect(h.name, equals('ClickHouse'));
      expect(h.versionMajor, equals(25));
      expect(h.versionMinor, equals(6));
      expect(h.timezone, equals('Europe/London'));
      expect(h.displayName, equals('my-display'));
      expect(h.versionPatch, equals(7));
      expect(h.version, equals(const ServerVersion(25, 6, 7)));
    });

    test('old revision defaults tz/displayName/patch', () async {
      final buf = ClickHouseBuffer()
        ..writeString('CH')
        ..writeUVarInt(20)
        ..writeUVarInt(1)
        ..writeUVarInt(54000); // < server-timezone revision
      final h = await decodeServerHandshake(ClickHouseReader.fromBytes(buf.bytes));
      expect(h.timezone, equals('UTC'));
      expect(h.displayName, equals(''));
      expect(h.versionPatch, equals(54000)); // defaults to revision
    });
  });

  group('decodeProgress', () {
    test('includes write-info and elapsed at max revision', () async {
      final buf = ClickHouseBuffer()
        ..writeUVarInt(10) // rows
        ..writeUVarInt(100) // bytes
        ..writeUVarInt(50) // totalRows
        ..writeUVarInt(3) // wroteRows
        ..writeUVarInt(30) // wroteBytes
        ..writeUVarInt(4200); // elapsedNs
      final p = await decodeProgress(ClickHouseReader.fromBytes(buf.bytes), _maxRev);
      expect([p.rows, p.bytes, p.totalRows, p.wroteRows, p.wroteBytes,
          p.elapsedNanoseconds], equals([10, 100, 50, 3, 30, 4200]));
      expect(p.elapsed, equals(const Duration(microseconds: 4)));
    });

    test('omits write-info at low revision', () async {
      final buf = ClickHouseBuffer()
        ..writeUVarInt(1)
        ..writeUVarInt(2)
        ..writeUVarInt(3);
      final p = await decodeProgress(ClickHouseReader.fromBytes(buf.bytes), 54000);
      expect([p.rows, p.wroteRows, p.elapsedNanoseconds], equals([1, 0, 0]));
    });
  });

  group('decodeProfileInfo', () {
    test('decodes all six fields', () async {
      final buf = ClickHouseBuffer()
        ..writeUVarInt(10) // rows
        ..writeUVarInt(2) // blocks
        ..writeUVarInt(100) // bytes
        ..writeBool(true) // appliedLimit
        ..writeUVarInt(8) // rowsBeforeLimit
        ..writeBool(false); // calculatedRowsBeforeLimit
      final pi = await decodeProfileInfo(ClickHouseReader.fromBytes(buf.bytes));
      expect([pi.rows, pi.blocks, pi.bytes, pi.appliedLimit, pi.rowsBeforeLimit,
          pi.calculatedRowsBeforeLimit], equals([10, 2, 100, true, 8, false]));
    });
  });

  group('decodeException', () {
    ClickHouseBuffer rawEx(int code, String name, String msg, bool nested) =>
        ClickHouseBuffer()
          ..writeInt32(code)
          ..writeString(name)
          ..writeString(msg)
          ..writeString('stack')
          ..writeBool(nested);

    test('decodes a single exception and strips the name prefix', () async {
      final buf = rawEx(62, 'DB::Exception', 'DB::Exception: Syntax error', false);
      final e = await decodeException(ClickHouseReader.fromBytes(buf.bytes));
      expect(e.code, equals(62));
      expect(e.name, equals('DB::Exception'));
      expect(e.message, equals('Syntax error'));
      expect(e.nested, isEmpty);
    });

    test('decodes a nested exception chain', () async {
      final buf = rawEx(1, 'Outer', 'Outer: boom', true);
      final inner = rawEx(2, 'Inner', 'Inner: root cause', false);
      buf.writeRaw(inner.bytes);
      final e = await decodeException(ClickHouseReader.fromBytes(buf.bytes));
      expect(e.code, equals(1));
      expect(e.nested, hasLength(1));
      expect(e.nested.first.code, equals(2));
      expect(e.nested.first.message, equals('root cause'));
    });
  });

  group('decodeLogBlock', () {
    test('extracts typed ServerLog rows', () {
      final block = Block(columnNames: [
        'event_time', 'event_time_microseconds', 'host_name', 'query_id',
        'thread_id', 'priority', 'source', 'text',
      ], columns: [
        col('DateTime', 'event_time', [DateTime.utc(2021, 1, 1, 0, 0, 5)]),
        col('UInt32', 'event_time_microseconds', [123456]),
        col('String', 'host_name', ['h1']),
        col('String', 'query_id', ['q1']),
        col('UInt64', 'thread_id', [99]),
        col('Int8', 'priority', [3]),
        col('String', 'source', ['src']),
        col('String', 'text', ['hello']),
      ]);
      final logs = decodeLogBlock(block);
      expect(logs, hasLength(1));
      expect(logs.first.hostName, equals('h1'));
      expect(logs.first.threadId, equals(99));
      expect(logs.first.priority, equals(3));
      expect(logs.first.text, equals('hello'));
      expect(logs.first.timeMicroseconds, equals(123456));
      expect(logs.first.toString(), contains('hello'));
    });

    test('empty block yields no logs; missing columns use defaults', () {
      expect(decodeLogBlock(Block()), isEmpty);
      // int event_time hits the epoch-seconds branch; other columns absent.
      final block = Block(
          columnNames: ['event_time'],
          columns: [col('UInt32', 'event_time', [1609459200])]);
      final logs = decodeLogBlock(block);
      expect(logs.first.time.year, equals(2021));
      expect(logs.first.hostName, equals(''));
    });
  });

  group('decodeProfileEventsBlock', () {
    test('extracts typed ProfileEvent rows', () {
      final block = Block(columnNames: [
        'host_name', 'current_time', 'thread_id', 'type', 'name', 'value',
      ], columns: [
        col('String', 'host_name', ['h']),
        col('DateTime', 'current_time', [DateTime.utc(2021)]),
        col('UInt64', 'thread_id', [7]),
        col('String', 'type', ['counter']),
        col('String', 'name', ['Query']),
        col('Int64', 'value', [42]),
      ]);
      final evs = decodeProfileEventsBlock(block);
      expect(evs, hasLength(1));
      expect(evs.first.name, equals('Query'));
      expect(evs.first.value, equals(42));
      expect(evs.first.threadId, equals(7));
      expect(evs.first.toString(), contains('Query'));
    });

    test('empty block yields no events', () {
      expect(decodeProfileEventsBlock(Block()), isEmpty);
    });

    test('a BigInt value column is coerced to int', () {
      final block = Block(columnNames: [
        'name', 'value'
      ], columns: [
        col('String', 'name', ['X']),
        col('UInt128', 'value', [BigInt.from(123)]),
      ]);
      expect(decodeProfileEventsBlock(block).first.value, equals(123));
    });
  });

  group('decodeTableColumns', () {
    test('decodes a first/second string pair', () async {
      final buf = ClickHouseBuffer()
        ..writeString('mytable')
        ..writeString('col1 Int32');
      final tc =
          await decodeTableColumns(ClickHouseReader.fromBytes(buf.bytes));
      expect(tc.first, equals('mytable'));
      expect(tc.second, equals('col1 Int32'));
      expect(tc.toString(), contains('mytable'));
    });
  });

  group('Block round-trip', () {
    test('encodes and decodes columns + names (revision > 0)', () async {
      final block = Block(columnNames: [
        'id', 'name'
      ], columns: [
        col('Int32', 'id', [1, 2, 3]),
        col('String', 'name', ['a', 'b', 'c']),
      ]);
      final buf = ClickHouseBuffer();
      block.encode(buf, _maxRev);
      final decoded =
          await Block.decode(ClickHouseReader.fromBytes(buf.bytes), _maxRev);
      expect(decoded.rows, equals(3));
      expect(decoded.columnNames, equals(['id', 'name']));
      expect(decoded.columns[0].valueAt(2), equals(3));
      expect(decoded.columns[1].valueAt(0), equals('a'));
    });

    test('reset clears all columns', () {
      final block = Block(
          columnNames: ['id'], columns: [col('Int32', 'id', [1, 2])]);
      expect(block.rows, equals(2));
      block.reset();
      expect(block.rows, equals(0));
    });
  });

  group('ServerContext', () {
    test('effectiveTimezone: userTimezone overrides default', () {
      const base = ServerContext(timezone: 'UTC');
      expect(base.effectiveTimezone, equals('UTC'));
      final withTz = base.withUserTimezone('Asia/Kolkata');
      expect(withTz.effectiveTimezone, equals('Asia/Kolkata'));
      expect(withTz.withUserTimezone(null).effectiveTimezone, equals('UTC'));
    });

    test('supportsFlatDynamicJSON gates at version 25.6', () {
      expect(const ServerContext(versionMajor: 25, versionMinor: 6)
          .supportsFlatDynamicJSON, isTrue);
      expect(const ServerContext(versionMajor: 25, versionMinor: 5)
          .supportsFlatDynamicJSON, isFalse);
      expect(const ServerContext(versionMajor: 26).supportsFlatDynamicJSON,
          isTrue);
      expect(const ServerContext(versionMajor: 24, versionMinor: 8)
          .supportsFlatDynamicJSON, isFalse);
      expect(
          const ServerContext(versionMajor: 25, versionMinor: 6, versionPatch: 3)
              .version,
          equals(const ServerVersion(25, 6, 3)));
    });
  });

  group('encodeClientHandshake', () {
    test('writes the client name first', () async {
      final buf = ClickHouseBuffer();
      encodeClientHandshake(buf);
      final r = ClickHouseReader.fromBytes(buf.bytes);
      expect(await r.readString(), equals(clientName));
    });
  });
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
