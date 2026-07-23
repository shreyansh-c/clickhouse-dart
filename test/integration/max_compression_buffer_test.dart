// A5: maxCompressionBuffer bounds how many bytes are compressed into a single
// frame on the send path. When an INSERT block's encoded size exceeds the
// threshold, it is split across multiple compressed frames (flushed to the
// socket between chunks) instead of being buffered whole. The server must
// reassemble the frames and decode the block correctly.
import 'package:clickhouse/clickhouse.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

ClickHouseOptions compressedOptions({int? maxCompressionBuffer}) =>
    ClickHouseOptions(
      host: testHost,
      port: testPort,
      database: testDatabase,
      username: testUser,
      password: testPassword,
      compress: true,
      compressionMethod: CompressionMethod.lz4,
      dsnMaxCompressionBuffer: maxCompressionBuffer,
      readTimeout: const Duration(seconds: 20),
    );

void main() {
  setUpAll(() async => requireServer());

  // A tiny threshold forces a multi-frame split for even a modest block.
  test('a small maxCompressionBuffer splits the insert into multiple frames '
      'that the server reassembles correctly', () async {
    final conn = await ClickHouseConnection.connect(
        compressedOptions(maxCompressionBuffer: 4096));
    try {
      await withTable(
        conn,
        'mcb_split',
        'CREATE TABLE mcb_split (id UInt32, payload String) '
            'ENGINE = MergeTree ORDER BY id',
        () async {
          const rows = 2000; // ~each row > 20 bytes → block ≫ 4096 → many frames
          final batch = await conn.prepareBatch('INSERT INTO mcb_split');
          for (var i = 0; i < rows; i++) {
            batch.addRow([i, 'payload-value-for-row-$i-padding-padding']);
          }
          await batch.send();

          final check = await conn.queryRow(
              'SELECT count() AS c, sum(id) AS s FROM mcb_split');
          expect(check!['c'], equals(rows));
          expect(check['s'], equals(rows * (rows - 1) ~/ 2));

          // A specific row survived the split intact.
          final one =
              await conn.queryRow('SELECT payload FROM mcb_split WHERE id = 1234');
          expect(one!['payload'],
              equals('payload-value-for-row-1234-padding-padding'));
        },
      );
    } finally {
      await conn.close();
    }
  });

  test('the default (no split) still round-trips the same data', () async {
    // No maxCompressionBuffer → the 10 MiB default → a single frame for a small
    // block. Control case proving the split path is what differs, not the data.
    final conn = await ClickHouseConnection.connect(compressedOptions());
    try {
      await withTable(
        conn,
        'mcb_nosplit',
        'CREATE TABLE mcb_nosplit (id UInt32, payload String) '
            'ENGINE = MergeTree ORDER BY id',
        () async {
          final batch = await conn.prepareBatch('INSERT INTO mcb_nosplit');
          for (var i = 0; i < 2000; i++) {
            batch.addRow([i, 'payload-value-for-row-$i-padding-padding']);
          }
          await batch.send();
          final c =
              await conn.queryRow('SELECT count() AS c FROM mcb_nosplit');
          expect(c!['c'], equals(2000));
        },
      );
    } finally {
      await conn.close();
    }
  });
}
