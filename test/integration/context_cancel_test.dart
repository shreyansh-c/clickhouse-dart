// Query cancellation via a per-query deadline. The deadline now spans the whole
// query (first-block fetch + streaming), so a slow query is aborted and the
// caller sees a TimeoutException. Server-side max_execution_time is also
// exercised as an independent enforcement path.
import 'dart:async';

import 'package:clickhouse_dart/clickhouse_dart.dart';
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
}
