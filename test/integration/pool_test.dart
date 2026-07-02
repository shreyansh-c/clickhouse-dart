import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  setUpAll(() async => requireServer());

  test('ping / exec / query through the pool', () async {
    final pool = getNativePool(maxOpen: 3);
    try {
      expect(await pool.ping(), isTrue);
      final rows = await pool.query('SELECT number FROM system.numbers LIMIT 5');
      int count = 0;
      while (await rows.next()) {
        count++;
      }
      await rows.close();
      expect(count, equals(5));
    } finally {
      await pool.close();
    }
  });

  test('a single connection is reused across requests', () async {
    final pool = getNativePool(maxOpen: 1);
    try {
      for (int i = 0; i < 5; i++) {
        expect(await pool.ping(), isTrue);
      }
    } finally {
      await pool.close();
    }
  });

  test('stats reflect open/idle counts', () async {
    final pool = getNativePool(maxOpen: 5);
    try {
      expect(pool.stats.open, equals(0));
      expect(pool.stats.maxOpen, equals(5));
      final rows = await pool.query('SELECT 1');
      expect(pool.stats.open, greaterThanOrEqualTo(1));
      await rows.close();
      expect(pool.stats.idle, greaterThanOrEqualTo(1));
    } finally {
      await pool.close();
    }
  });

  test('maxIdle discards connections over the idle limit', () async {
    final pool = ClickHousePool(options: testOptions(), maxOpen: 5, maxIdle: 1);
    try {
      final r1 = await pool.query('SELECT 1');
      final r2 = await pool.query('SELECT 2');
      final r3 = await pool.query('SELECT 3');
      expect(pool.stats.open, equals(3));
      await r1.close();
      await r2.close();
      await r3.close();
      expect(pool.stats.idle, equals(1));
      expect(pool.stats.open, equals(1));
    } finally {
      await pool.close();
    }
  });

  test('waitTimeout throws when all connections are in use', () async {
    final pool = ClickHousePool(
      options: testOptions(),
      maxOpen: 1,
      waitTimeout: const Duration(milliseconds: 100),
    );
    try {
      final rows = await pool.query('SELECT 1');
      await rows.next();
      // An acquire timeout surfaces as ErrAcquireConnTimeout.
      await expectLater(
          () => pool.query('SELECT 2'), throwsA(isA<ErrAcquireConnTimeout>()));
      await rows.close();
    } finally {
      await pool.close();
    }
  });

  test('idleTimeout evicts idle connections', () async {
    final pool = ClickHousePool(
      options: testOptions(),
      maxOpen: 5,
      idleTimeout: const Duration(milliseconds: 50),
    );
    try {
      final rows = await pool.query('SELECT 1');
      await rows.close();
      expect(pool.stats.idle, equals(1));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final rows2 = await pool.query('SELECT 2');
      expect(await rows2.next(), isTrue);
      await rows2.close();
    } finally {
      await pool.close();
    }
  });

  test('stats toString is human-readable', () async {
    final pool = getNativePool(maxOpen: 3);
    try {
      final s = pool.stats.toString();
      expect(s, contains('open='));
      expect(s, contains('idle='));
      expect(s, contains('maxOpen=3'));
    } finally {
      await pool.close();
    }
  });
}
