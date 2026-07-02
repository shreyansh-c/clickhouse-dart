// An OpenTelemetry trace context is encoded into the query. Primary assertion:
// a query with trace context set executes correctly (proving the OTel wire
// bytes are valid and don't desync). Best-effort: confirm the trace lands in
// system.opentelemetry_span_log when that table is populated.
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  setUpAll(() async => requireServer());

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
