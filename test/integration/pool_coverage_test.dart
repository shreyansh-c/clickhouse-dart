// Targeted coverage for pool.dart branches not exercised by pool_test.dart:
// serverVersion, prepareBatch (both modes), asyncInsert, error-release,
// waiter-success, connect-failure, release-side lifetime, health-check, freeBuffer.
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

Future<int> _count(ClickHousePool pool, String table) async {
  final r = await pool.query('SELECT count() AS c FROM $table');
  await r.next();
  final c = r.get<Object>(0).toString();
  await r.close();
  return int.parse(c);
}

void main() {
  setUpAll(() async => (await requireServer()).close());

  test('serverVersion acquires, reads handshake, releases', () async {
    final pool = getNativePool();
    try {
      final v = await pool.serverVersion();
      expect(v.versionMajor, greaterThan(0));
      expect(pool.stats.idle, equals(1)); // released back
    } finally {
      await pool.close();
    }
  });

  test('prepareBatch (holding a connection) inserts', () async {
    final pool = getNativePool();
    try {
      await pool.exec('DROP TABLE IF EXISTS pool_batch_a');
      await pool.exec('CREATE TABLE pool_batch_a (id UInt32) ENGINE = Memory');
      final batch = await pool.prepareBatch('INSERT INTO pool_batch_a');
      batch..addRow([1])..addRow([2])..addRow([3]);
      await batch.send();
      expect(await _count(pool, 'pool_batch_a'), equals(3));
    } finally {
      await pool.exec('DROP TABLE IF EXISTS pool_batch_a').catchError((_) {});
      await pool.close();
    }
  });

  test('prepareBatch(releaseConnection: true) frees the slot then re-acquires',
      () async {
    final pool = getNativePool(maxOpen: 1);
    try {
      await pool.exec('DROP TABLE IF EXISTS pool_batch_b');
      await pool.exec('CREATE TABLE pool_batch_b (id UInt32) ENGINE = Memory');
      final batch = await pool.prepareBatch('INSERT INTO pool_batch_b',
          releaseConnection: true);
      // Connection was returned after schema fetch → the pool is free to use.
      expect(pool.stats.idle, equals(1));
      batch..addRow([10])..addRow([20]);
      await batch.send(); // re-acquires for the send
      expect(await _count(pool, 'pool_batch_b'), equals(2));
    } finally {
      await pool.exec('DROP TABLE IF EXISTS pool_batch_b').catchError((_) {});
      await pool.close();
    }
  });

  test('asyncInsert through the pool', () async {
    final pool = getNativePool();
    try {
      await pool.exec('DROP TABLE IF EXISTS pool_async');
      await pool.exec('CREATE TABLE pool_async (id UInt32) ENGINE = Memory');
      await pool.asyncInsert('INSERT INTO pool_async VALUES (1), (2)',
          wait: true);
      expect(await _count(pool, 'pool_async'), equals(2));
    } finally {
      await pool.exec('DROP TABLE IF EXISTS pool_async').catchError((_) {});
      await pool.close();
    }
  });

  test('a failed query releases the connection as an error', () async {
    final pool = getNativePool(maxOpen: 2);
    try {
      await expectLater(pool.query('SELECT * FROM no_such_table_xyz'),
          throwsA(isA<ClickHouseException>()));
      // Errored connection was discarded, not pooled.
      expect(pool.stats.open, equals(0));
      expect(pool.stats.idle, equals(0));
      // Pool is still usable afterward.
      final r = await pool.query('SELECT 1');
      await r.close();
    } finally {
      await pool.close();
    }
  });

  test('a waiter is satisfied when a connection is released', () async {
    final pool = getNativePool(maxOpen: 1);
    try {
      final r1 = await pool.query('SELECT 1'); // holds the sole connection
      final f2 = pool.query('SELECT 2'); // must queue as a waiter
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(pool.stats.waiters, equals(1));
      await r1.close(); // release → hands the connection to the waiter
      final r2 = await f2;
      expect(await r2.next(), isTrue);
      await r2.close();
    } finally {
      await pool.close();
    }
  });

  test('connect failure decrements open and rethrows', () async {
    final pool =
        ClickHousePool(options: testOptions().copyWith(port: 1), maxOpen: 2);
    try {
      await expectLater(pool.query('SELECT 1'), throwsA(isA<StateError>()));
      expect(pool.stats.open, equals(0));
    } finally {
      await pool.close();
    }
  });

  test('a connection past maxLifetime is closed on release, not pooled',
      () async {
    final pool = ClickHousePool(
        options: testOptions(),
        maxOpen: 2,
        maxLifetime: const Duration(milliseconds: 1));
    try {
      final r = await pool.query('SELECT 1');
      await r.next();
      await r.close(); // release: connectedAt is already > 1ms ago → closed
      expect(pool.stats.idle, equals(0));
    } finally {
      await pool.close();
    }
  });

  test('an idle connection is health-checked before reuse', () async {
    final pool = ClickHousePool(
        options: testOptions(),
        maxOpen: 1,
        healthCheckInterval: const Duration(milliseconds: 1));
    try {
      final r1 = await pool.query('SELECT 1');
      await r1.close(); // now idle
      await Future<void>.delayed(const Duration(milliseconds: 15));
      // Idle longer than the health-check interval → pinged before hand-out.
      final r2 = await pool.query('SELECT 2');
      expect(await r2.next(), isTrue);
      await r2.close();
    } finally {
      await pool.close();
    }
  });

  test('freeBufferOnRelease releases the write buffer', () async {
    final pool = ClickHousePool(
        options: testOptions(), maxOpen: 1, freeBufferOnRelease: true);
    try {
      final r = await pool.query('SELECT 1');
      await r.close(); // release path calls conn.freeBuffer()
      expect(pool.stats.idle, equals(1));
    } finally {
      await pool.close();
    }
  });
}
