// Query cancellation via a per-query deadline. The deadline now spans the whole
// query (first-block fetch + streaming), so a slow query is aborted and the
// caller sees a TimeoutException. Server-side max_execution_time is also
// exercised as an independent enforcement path.
import 'dart:async';

import 'package:clickhouse/clickhouse.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  setUpAll(() async => requireServer());

  test('client-side timeout aborts a slow streaming query', () async {
    // Fresh throwaway connection — a cancelled query closes it.
    final conn = await getNativeConnection();
    try {
      await expectLater(
        () async {
          // max_block_size=1 → one row per block, each sleeping 0.2s (under the
          // server's 3s/block cap), so the result streams slowly over ~10s and
          // the 600ms deadline fires mid-stream.
          final rows = await conn.query(
            'SELECT number, sleepEachRow(0.2) FROM system.numbers LIMIT 50',
            timeout: const Duration(milliseconds: 600),
            settings: {'max_block_size': 1},
          );
          while (await rows.next()) {}
          await rows.close();
        }(),
        throwsA(isA<TimeoutException>()),
      );
    } finally {
      await conn.close();
    }
  });

  test('server-side max_execution_time aborts a slow query', () async {
    final conn = await getNativeConnection();
    try {
      await expectLater(
        () async {
          final rows = await conn.query(
            'SELECT sum(sleepEachRow(0.3)) FROM system.numbers LIMIT 100',
            settings: {'max_execution_time': 1},
          );
          while (await rows.next()) {}
          await rows.close();
        }(),
        throwsA(isA<ClickHouseException>()),
      );
    } finally {
      await conn.close();
    }
  });

  // A7: external cancellation via a cancelTrigger future (≈ Go context cancel).
  group('external cancellation (A7)', () {
    test('completing cancelTrigger aborts a slow streaming query', () async {
      final conn = await getNativeConnection();
      final cancel = Completer<void>();
      try {
        // Trip the trigger shortly after the query starts streaming.
        Timer(const Duration(milliseconds: 400), cancel.complete);
        await expectLater(
          () async {
            final rows = await conn.query(
              'SELECT number, sleepEachRow(0.2) FROM system.numbers LIMIT 50',
              settings: {'max_block_size': 1},
              cancelTrigger: cancel.future,
            );
            while (await rows.next()) {}
            await rows.close();
          }(),
          throwsA(isA<QueryCancelledException>()),
        );
      } finally {
        await conn.close();
      }
    });

    test('cancelTrigger aborts a slow exec()', () async {
      final conn = await getNativeConnection();
      final cancel = Completer<void>();
      try {
        Timer(const Duration(milliseconds: 400), cancel.complete);
        await expectLater(
          conn.exec(
            'SELECT sum(sleepEachRow(0.2)) FROM system.numbers LIMIT 50 '
            'FORMAT Null',
            settings: {'max_block_size': 1},
            cancelTrigger: cancel.future,
          ),
          throwsA(isA<QueryCancelledException>()),
        );
      } finally {
        await conn.close();
      }
    });

    test('an already-satisfied trigger from a prior query does NOT cancel a '
        'later one on a reused connection', () async {
      final conn = await getNativeConnection();
      try {
        // First query completes normally; its trigger fires only afterward.
        final late = Completer<void>();
        final r1 = await conn.query('SELECT 1', cancelTrigger: late.future);
        await r1.next();
        await r1.close();
        // Now the old trigger fires — it must NOT affect the next query.
        late.complete();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final r2 = await conn.query('SELECT 2');
        expect(await r2.next(), isTrue);
        expect(r2.get<int>(0), equals(2));
        await r2.close();
      } finally {
        await conn.close();
      }
    });

    test('a never-fired trigger leaves a normal query unaffected', () async {
      final conn = await getNativeConnection();
      final cancel = Completer<void>(); // never completed
      try {
        final rows =
            await conn.query('SELECT 7', cancelTrigger: cancel.future);
        await rows.next();
        expect(rows.get<int>(0), equals(7));
        await rows.close();
      } finally {
        await conn.close();
      }
    });
  });
}
