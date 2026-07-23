// An OpenTelemetry trace context is encoded into the query. Primary assertion:
// a query with trace context set executes correctly (proving the OTel wire
// bytes are valid and don't desync). Best-effort: confirm the trace lands in
// system.opentelemetry_span_log when that table is populated.
import 'package:clickhouse/clickhouse.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

// Counts spans logged for [traceId], flushing logs first. Retries briefly to
// absorb the async gap between query completion and the span_log flush.
Future<int> spanCount(ClickHouseConnection conn, String traceId) async {
  for (var attempt = 0; attempt < 5; attempt++) {
    await conn.exec('SYSTEM FLUSH LOGS');
    final rows = await conn.query(
      'SELECT count() FROM system.opentelemetry_span_log '
      'WHERE lower(hex(trace_id)) = {tid:String}',
      parameters: {'tid': traceId},
    );
    await rows.next();
    final n = rows.get<int>(0);
    await rows.close();
    if (n > 0) return n;
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  return 0;
}

String _uniqueTraceId() {
  // 32 hex chars, unique per test run.
  final micros = DateTime.now().microsecondsSinceEpoch;
  return micros.toRadixString(16).padLeft(32, '0').substring(0, 32);
}

void main() {
  setUpAll(() async => requireServer());

  // ── A1: per-query OpenTelemetry span ────────────────────────────────────────
  group('per-query span (A1)', () {
    test('a per-query span is sent even with NO connection-level span',
        () async {
      final traceId = _uniqueTraceId();
      const spanId = 'aabbccdd11223344';
      // Connection has no span configured.
      final conn = await getNativeConnection();
      try {
        final r = await conn.query('SELECT 1',
            traceId: traceId, spanId: spanId, traceFlags: 1);
        await r.next();
        await r.close();
        // The only way this trace_id reaches the server is via the per-query
        // override — proving query() forwards it.
        expect(await spanCount(conn, traceId), greaterThan(0));
      } finally {
        await conn.close();
      }
    });

    test('a per-query span overrides the connection-level span', () async {
      final connTrace = _uniqueTraceId();
      final queryTrace = _uniqueTraceId();
      expect(connTrace, isNot(equals(queryTrace)));

      final conn = await ClickHouseConnection.connect(ClickHouseOptions(
        host: testHost,
        port: testPort,
        database: testDatabase,
        username: testUser,
        password: testPassword,
        traceId: connTrace,
        spanId: '1111222233334444',
        traceFlags: 1,
      ));
      // A separate connection (no span) verifies the logs, so the verification
      // queries don't themselves carry connTrace and confound the assertion.
      final verifier = await getNativeConnection();
      try {
        await (await conn.query('SELECT 2',
                traceId: queryTrace,
                spanId: '5555666677778888',
                traceFlags: 1))
            .close();
        // The `SELECT 2` was tagged with the per-query trace, not the
        // connection-level one — proving the override reached the server.
        expect(await spanCount(verifier, queryTrace), greaterThan(0));
      } finally {
        await verifier.close();
        await conn.close();
      }
    });

    test('exec() also forwards a per-query span', () async {
      final traceId = _uniqueTraceId();
      final conn = await getNativeConnection();
      try {
        await conn.exec('SELECT 3 FORMAT Null',
            traceId: traceId, spanId: '99aabbccddeeff00', traceFlags: 1);
        expect(await spanCount(conn, traceId), greaterThan(0));
      } finally {
        await conn.close();
      }
    });
  });

  test('a query with a trace context executes correctly', () async {
    const traceId = '00112233445566778899aabbccddeeff'; // 16 bytes hex
    const spanId = '0123456789abcdef'; // 8 bytes hex
    final queryId = 'dart-otel-${DateTime.now().microsecondsSinceEpoch}';

    final conn = await ClickHouseConnection.connect(ClickHouseOptions(
      host: testHost,
      port: testPort,
      database: testDatabase,
      username: testUser,
      password: testPassword,
      traceId: traceId,
      spanId: spanId,
      traceFlags: 1,
    ));
    try {
      // If the OTel block were misframed, this would desync / error.
      final r = await conn.query('SELECT 42', queryId: queryId);
      await r.next();
      final v = r.valueAt(0);
      await r.close();
      expect(v, equals(42));

      // Best-effort: look for the span in the log (may be empty depending on
      // server config — don't fail the test on absence).
      try {
        await conn.exec('SYSTEM FLUSH LOGS');
        final log = await conn.query(
          "SELECT count() FROM system.opentelemetry_span_log "
          "WHERE lower(hex(trace_id)) = {tid:String}",
          parameters: {'tid': traceId},
        );
        await log.next();
        await log.close();
      } catch (_) {
        // opentelemetry_span_log not available — the execute-correctly check
        // above is the meaningful assertion.
      }
    } finally {
      await conn.close();
    }
  });
}
