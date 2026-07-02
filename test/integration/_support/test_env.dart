// Integration test harness.
//
// a single place that resolves connection config (from environment, with local
// Docker defaults), hands out connections, and cleans up temporary tables.
//
// Config via environment (defaults target the `clickhouse-dart-test` container):
//   CLICKHOUSE_HOST      (localhost)
//   CLICKHOUSE_PORT      (9000)
//   CLICKHOUSE_USERNAME  (default)
//   CLICKHOUSE_PASSWORD  ("")
//   CLICKHOUSE_DATABASE  (default)
//
// Integration tests REQUIRE a reachable ClickHouse — they must fail loudly, not
// skip, when the DB is absent (a skipped integration test hides real breakage).
// Suites simply connect in `setUpAll`; if the server is down, `getNativeConnection`
// throws and the whole suite fails with a clear message via `requireServer`.

import 'dart:io';

import 'package:clickhouse_dart/clickhouse_dart.dart';

String _env(String key, String fallback) =>
    Platform.environment[key]?.trim().isNotEmpty == true
        ? Platform.environment[key]!.trim()
        : fallback;

String get testHost => _env('CLICKHOUSE_HOST', 'localhost');
int get testPort => int.parse(_env('CLICKHOUSE_PORT', '9000'));
String get testUser => _env('CLICKHOUSE_USERNAME', 'default');
String get testPassword => _env('CLICKHOUSE_PASSWORD', '');
String get testDatabase => _env('CLICKHOUSE_DATABASE', 'default');

/// Base options for the native TCP transport. Pass overrides for compression
/// and settings per test.
ClickHouseOptions testOptions({
  bool compress = false,
  CompressionMethod? compressionMethod,
  Map<String, dynamic> settings = const {},
}) =>
    ClickHouseOptions(
      host: testHost,
      port: testPort,
      database: testDatabase,
      username: testUser,
      password: testPassword,
      compress: compress,
      compressionMethod: compressionMethod,
      settings: settings,
      // Bound reads so a protocol desync (e.g. an experimental type on an older
      // server) surfaces as a ReadTimeoutException the test can handle, rather
      // than hanging until the test-framework timeout.
      readTimeout: const Duration(seconds: 20),
    );

/// Opens a fresh native connection.
Future<ClickHouseConnection> getNativeConnection({
  bool compress = false,
  CompressionMethod? compressionMethod,
  Map<String, dynamic> settings = const {},
}) =>
    ClickHouseConnection.connect(testOptions(
      compress: compress,
      compressionMethod: compressionMethod,
      settings: settings,
    ));

/// Opens a pool against the test server.
ClickHousePool getNativePool({int maxOpen = 5}) =>
    ClickHousePool(options: testOptions(), maxOpen: maxOpen);

/// Opens a connection and immediately closes it, throwing a clear [StateError]
/// if the server is unreachable. Integration suites must NOT skip when the DB
/// is down — a missing server is a hard failure, not a pass.
Future<ClickHouseConnection> requireServer() async {
  try {
    return await ClickHouseConnection.connect(testOptions())
        .timeout(const Duration(seconds: 5));
  } catch (e) {
    throw StateError(
        'Integration tests require a running ClickHouse at $testHost:$testPort '
        '(got: $e). Start it with `docker start clickhouse-dart-test`.');
  }
}

/// Runs [body] against a freshly (re)created table, then always drops it.
///
/// [ddl] is the full `CREATE TABLE <name> (...) ENGINE ...` statement.
Future<void> withTable(
  ClickHouseConnection conn,
  String name,
  String ddl,
  Future<void> Function() body,
) async {
  await conn.exec('DROP TABLE IF EXISTS $name');
  await conn.exec(ddl);
  try {
    await body();
  } finally {
    await conn.exec('DROP TABLE IF EXISTS $name').catchError((_) {});
  }
}
