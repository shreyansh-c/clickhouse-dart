// Native transport supports None / LZ4 / LZ4HC / ZSTD. LZ4 is covered here;
// ZSTD is deferred to a future codec package (registerCodec hook).
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  group('LZ4', () {
    late ClickHouseConnection conn;

    setUpAll(() async {
      await requireServer();
      conn = await getNativeConnection(
          compress: true, compressionMethod: CompressionMethod.lz4);
    });
    tearDownAll(() async => conn.close());

    test('compressed SELECT returns correct scalar data', () async {
      final rows = await conn.query("SELECT 'hello' AS s, 42 AS n");
      expect(await rows.next(), isTrue);
      expect(rows.valueAt(0), equals('hello'));
      expect(rows.valueAt(1), equals(42));
      await rows.close();
    });

    test('compressed SELECT streams many rows', () async {
      final rows =
          await conn.query('SELECT number FROM system.numbers LIMIT 1000');
      int count = 0;
      while (await rows.next()) {
        count++;
      }
      await rows.close();
      expect(count, equals(1000));
    });

    test('compressed batch insert round-trip', () async {
      await withTable(
        conn,
        'test_lz4',
        'CREATE TABLE test_lz4 (id UInt32, name String) ENGINE = Memory',
        () async {
          final batch = await conn.prepareBatch('INSERT INTO test_lz4');
          for (int i = 0; i < 100; i++) {
            batch.addRow([i, 'row$i']);
          }
          await batch.send();
          final rows = await conn.query('SELECT count() FROM test_lz4');
          expect(await rows.next(), isTrue);
          expect(rows.valueAt(0), equals(100));
          await rows.close();
        },
      );
    });
  });
}
