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
