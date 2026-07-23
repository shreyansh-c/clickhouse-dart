// Native transport supports None / LZ4 / LZ4HC / ZSTD. All are covered here;
// ZSTD uses the in-package pure-Dart codec (zstd.dart), overridable via
// registerCodec.
import 'package:clickhouse/clickhouse.dart';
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

  // A9: LZ4HC now runs a real high-compression encoder. The server must accept
  // and correctly decode our HC-compressed insert blocks (they are standard LZ4
  // frames on the wire), and SELECTs decompress as usual.
  group('LZ4HC', () {
    late ClickHouseConnection conn;

    setUpAll(() async {
      await requireServer();
      conn = await getNativeConnection(
          compress: true, compressionMethod: CompressionMethod.lz4hc);
    });
    tearDownAll(() async => conn.close());

    test('HC-compressed SELECT returns correct scalar data', () async {
      final rows = await conn.query("SELECT 'hc-hello' AS s, 7 AS n");
      expect(await rows.next(), isTrue);
      expect(rows.valueAt(0), equals('hc-hello'));
      expect(rows.valueAt(1), equals(7));
      await rows.close();
    });

    test('server decodes an HC-compressed batch insert (highly repetitive '
        'data that exercises long matches)', () async {
      await withTable(
        conn,
        'test_lz4hc',
        'CREATE TABLE test_lz4hc (id UInt32, name String) ENGINE = Memory',
        () async {
          final batch = await conn.prepareBatch('INSERT INTO test_lz4hc');
          // Repetitive payloads give HC long-range matches to compress.
          for (int i = 0; i < 500; i++) {
            batch.addRow([i, 'the-same-long-repeating-payload-value-$i']);
          }
          await batch.send();

          final rows = await conn.query(
              'SELECT count(), sum(id) FROM test_lz4hc');
          expect(await rows.next(), isTrue);
          expect(rows.get<int>(0), equals(500));
          expect(rows.get<int>(1), equals(500 * 499 ~/ 2));
          await rows.close();

          // Spot-check a specific row survived the HC round-trip intact.
          final one = await conn.queryRow(
              "SELECT name FROM test_lz4hc WHERE id = 123");
          expect(one!['name'],
              equals('the-same-long-repeating-payload-value-123'));
        },
      );
    });
  });

  // A10: ZSTD via the in-package pure-Dart codec. Our encoder must produce
  // frames the server (libzstd) decodes, and — with the server configured to
  // compress its RESPONSES with zstd — our decoder must read real libzstd
  // output.
  group('ZSTD', () {
    late ClickHouseConnection conn;

    setUpAll(() async {
      await requireServer();
      conn = await getNativeConnection(
        compress: true,
        compressionMethod: CompressionMethod.zstd,
        // Make the server compress responses with zstd, exercising our decoder
        // against genuine libzstd frames.
        settings: {'network_compression_method': 'ZSTD'},
      );
    });
    tearDownAll(() async => conn.close());

    test('zstd-compressed SELECT decodes real libzstd server frames', () async {
      // Enough rows that the response block is zstd-compressed by the server.
      final rows =
          await conn.query('SELECT number, toString(number) AS s '
              'FROM system.numbers LIMIT 5000');
      var count = 0;
      var checksum = 0;
      while (await rows.next()) {
        expect(rows.get<String>(1), equals(rows.get<int>(0).toString()));
        checksum += rows.get<int>(0);
        count++;
      }
      await rows.close();
      expect(count, equals(5000));
      expect(checksum, equals(5000 * 4999 ~/ 2));
    });

    test('server decodes our zstd-compressed batch insert', () async {
      await withTable(
        conn,
        'test_zstd',
        'CREATE TABLE test_zstd (id UInt32, payload String) ENGINE = Memory',
        () async {
          final batch = await conn.prepareBatch('INSERT INTO test_zstd');
          for (var i = 0; i < 1000; i++) {
            batch.addRow([i, 'zstd-payload-row-$i-with-some-repetition']);
          }
          await batch.send();

          final check = await conn.queryRow(
              'SELECT count() AS c, sum(id) AS s FROM test_zstd');
          expect(check!['c'], equals(1000));
          expect(check['s'], equals(1000 * 999 ~/ 2));

          final one = await conn
              .queryRow('SELECT payload FROM test_zstd WHERE id = 500');
          expect(one!['payload'],
              equals('zstd-payload-row-500-with-some-repetition'));
        },
      );
    });
  });
}
