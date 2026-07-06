// DSN parsing (no server).
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

void main() {
  group('ClickHouseOptions.fromDsn', () {
    test('parses a full URL', () {
      final o =
          ClickHouseOptions.fromDsn('clickhouse://myuser:mypass@myhost:9001/mydb');
      expect(o.host, equals('myhost'));
      expect(o.port, equals(9001));
      expect(o.database, equals('mydb'));
      expect(o.username, equals('myuser'));
      expect(o.password, equals('mypass'));
      expect(o.secure, isFalse);
      expect(o.compress, isFalse);
    });

    test('clickhouses scheme enables TLS and default secure port', () {
      final o = ClickHouseOptions.fromDsn('clickhouses://host');
      expect(o.secure, isTrue);
      expect(o.port, equals(9440));
    });

    test('compress query param', () {
      final o = ClickHouseOptions.fromDsn('clickhouse://localhost?compress=true');
      expect(o.compress, isTrue);
    });

    test('defaults', () {
      final o = ClickHouseOptions.fromDsn('clickhouse://localhost');
      expect(o.host, equals('localhost'));
      expect(o.port, equals(9000));
      expect(o.database, equals('default'));
      expect(o.username, equals('default'));
      expect(o.password, equals(''));
    });

    test('unrecognised params fall through to settings (numeric → int)', () {
      // "true"/"false" become 1/0, everything else stays a string.
      final o = ClickHouseOptions.fromDsn(
          'clickhouse://localhost?max_threads=4&enable_json_type=1');
      expect(o.settings['max_threads'], equals(4));
      expect(o.settings['enable_json_type'], equals(1));
    });

    test('client_info_product populates ClientInfo.products', () {
      final o = ClickHouseOptions.fromDsn(
          'clickhouse://localhost:9000/default?client_info_product=foo/1.0,bar/2.1');
      expect(o.clientInfo, isNotNull);
      expect(o.clientInfo!.products.length, equals(2));
      expect(o.clientInfo!.products[0].name, equals('foo'));
      expect(o.clientInfo!.products[0].version, equals('1.0'));
    });

    test('absent client_info_product yields null clientInfo', () {
      final o = ClickHouseOptions.fromDsn('clickhouse://localhost:9000/default');
      expect(o.clientInfo, isNull);
    });

    test('throws on an unsupported scheme', () {
      expect(() => ClickHouseOptions.fromDsn('http://localhost'),
          throwsArgumentError);
    });

    test('duration params parse every unit', () {
      final o = ClickHouseOptions.fromDsn('clickhouse://h?'
          'dial_timeout=5s&query_timeout=2m&read_timeout=250ms&'
          'conn_max_lifetime=1h&max_idle_conn_lifetime=500us');
      expect(o.connectTimeout, equals(const Duration(seconds: 5)));
      expect(o.queryTimeout, equals(const Duration(minutes: 2)));
      expect(o.readTimeout, equals(const Duration(milliseconds: 250)));
      expect(o.dsnConnMaxLifetime, equals(const Duration(hours: 1)));
      expect(o.dsnMaxIdleConnLifetime, equals(const Duration(microseconds: 500)));
    });

    test('duration accepts ns unit and float-seconds fallback', () {
      final o = ClickHouseOptions.fromDsn(
          'clickhouse://h?dial_timeout=1000000ns&read_timeout=1e3');
      expect(o.connectTimeout, equals(const Duration(milliseconds: 1)));
      // "1e3" fails the unit regex → parsed as float seconds (1000s).
      expect(o.readTimeout, equals(const Duration(seconds: 1000)));
    });

    test('an unparseable duration is ignored (null)', () {
      final o = ClickHouseOptions.fromDsn('clickhouse://h?query_timeout=soon');
      expect(o.queryTimeout, isNull);
    });

    test('compression_method selects the codec and enables compress', () {
      for (final entry in {
        'none': CompressionMethod.none,
        'lz4': CompressionMethod.lz4,
        'lz4hc': CompressionMethod.lz4hc,
        'zstd': CompressionMethod.zstd,
        'gzip': CompressionMethod.gzip,
        'deflate': CompressionMethod.deflate,
        'br': CompressionMethod.brotli,
        'brotli': CompressionMethod.brotli,
      }.entries) {
        final o = ClickHouseOptions.fromDsn(
            'clickhouse://h?compression_method=${entry.key}');
        expect(o.compressionMethod, equals(entry.value), reason: entry.key);
        expect(o.compress, isTrue, reason: entry.key);
      }
    });

    test('integer pool/buffer params parse', () {
      final o = ClickHouseOptions.fromDsn('clickhouse://h?'
          'max_open_conns=20&max_idle_conns=5&block_buffer_size=8&'
          'max_compression_buffer=1024&compress_level=3');
      expect(o.dsnMaxOpenConns, equals(20));
      expect(o.dsnMaxIdleConns, equals(5));
      expect(o.dsnBlockBufferSize, equals(8));
      expect(o.dsnMaxCompressionBuffer, equals(1024));
      expect(o.compressLevel, equals(3));
    });

    test('connection_open_strategy maps each variant', () {
      String host(String s) => 'clickhouse://h?connection_open_strategy=$s';
      expect(ClickHouseOptions.fromDsn(host('round_robin')).connOpenStrategy,
          equals(ConnOpenStrategy.roundRobin));
      expect(ClickHouseOptions.fromDsn(host('random')).connOpenStrategy,
          equals(ConnOpenStrategy.random));
      expect(ClickHouseOptions.fromDsn(host('in_order')).connOpenStrategy,
          equals(ConnOpenStrategy.inOrder));
    });

    test('TLS params: secure / skip_verify / tls_server_name', () {
      final o = ClickHouseOptions.fromDsn('clickhouse://h?'
          'secure=true&skip_verify=1&tls_server_name=ch.example.com');
      expect(o.secure, isTrue);
      expect(o.skipVerify, isTrue);
      expect(o.tlsServerName, equals('ch.example.com'));
    });

    test('comma-separated hosts populate addresses', () {
      final o = ClickHouseOptions.fromDsn('clickhouse://h1,h2:9000/db');
      expect(o.addresses, equals(['h1', 'h2']));
      expect(o.host, equals('h1'));
    });
  });

  group('ClickHouseOptions.copyWith', () {
    test('overrides the given fields and preserves the rest', () {
      const base = ClickHouseOptions(
        host: 'h',
        port: 9001,
        database: 'db',
        username: 'u',
        password: 'p',
        compress: true,
      );
      final c = base.copyWith(username: 'other', password: 'secret');
      expect(c.username, equals('other'));
      expect(c.password, equals('secret'));
      // Untouched fields carry over.
      expect(c.host, equals('h'));
      expect(c.port, equals(9001));
      expect(c.database, equals('db'));
      expect(c.compress, isTrue);
    });

    test('no arguments returns an equivalent copy', () {
      const base = ClickHouseOptions(host: 'x', port: 1234);
      final c = base.copyWith();
      expect(c.host, equals('x'));
      expect(c.port, equals(1234));
    });
  });
}
