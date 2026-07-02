// Deflection fix (task #22): starting a new operation while a prior query's
// Rows is still open must throw a clear StateError, not deadlock.
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  late ClickHouseConnection conn;

  setUpAll(() async {
    await requireServer();
    conn = await getNativeConnection();
  });
  tearDownAll(() async => conn.close());

  test('new op with an open Rows throws instead of hanging', () async {
    final rows = await conn.query('SELECT number FROM system.numbers LIMIT 100');
    await rows.next(); // consume one row, leave the stream open
    // A second operation on the same connection must fail fast.
    await expectLater(conn.exec('SELECT 1'), throwsA(isA<StateError>()));
    await rows.close();
  });

  test('after closing Rows, the connection is usable again', () async {
    final rows = await conn.query('SELECT 1');
    await rows.next();
    await rows.close();
    // No error now.
    final r2 = await conn.query('SELECT 2');
    await r2.next();
    final v = r2.valueAt(0);
    await r2.close();
    expect(v, equals(2));
  });

  test('a fully-drained (but not explicitly closed) Rows also frees the conn',
      () async {
    final rows = await conn.query('SELECT number FROM system.numbers LIMIT 3');
    while (await rows.next()) {} // drain to completion → isClosed
    final r2 = await conn.query('SELECT 42');
    await r2.next();
    final v = r2.valueAt(0);
    await r2.close();
    expect(v, equals(42));
  });
}
