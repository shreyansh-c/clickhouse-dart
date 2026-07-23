// Unit tests for connect()'s address resolution — specifically that a request
// with no usable address fails fast with the ErrAcquireConnNoAddress sentinel
// (mirrors clickhouse-go), rather than a generic error.
import 'package:clickhouse/clickhouse.dart';
import 'package:test/test.dart';

void main() {
  group('connect() address resolution', () {
    test('blank host + no addresses throws ErrAcquireConnNoAddress', () {
      expect(
        () => ClickHouseConnection.connect(
            const ClickHouseOptions(host: '')),
        throwsA(isA<ErrAcquireConnNoAddress>()),
      );
    });

    test('an all-blank addresses list throws ErrAcquireConnNoAddress', () {
      expect(
        () => ClickHouseConnection.connect(
            const ClickHouseOptions(host: '', addresses: ['', '  '])),
        throwsA(isA<ErrAcquireConnNoAddress>()),
      );
    });

    test('the sentinel is a ClickHouseError with a clear message', () {
      const e = ErrAcquireConnNoAddress();
      expect(e, isA<ClickHouseError>());
      expect(e.toString(), contains('no valid address'));
    });

    test('a non-empty host does NOT trigger the sentinel '
        '(it fails to connect instead)', () async {
      // Unreachable port → a connection failure, but NOT ErrAcquireConnNoAddress.
      await expectLater(
        ClickHouseConnection.connect(
            const ClickHouseOptions(host: '127.0.0.1', port: 1)),
        throwsA(isNot(isA<ErrAcquireConnNoAddress>())),
      );
    });
  });

  group('DialContext (B2)', () {
    test('carries the resolved address, connId and options', () {
      const opts = ClickHouseOptions(host: 'h', port: 9000, username: 'u');
      const ctx =
          DialContext(host: 'h', port: 9000, connId: 3, options: opts);
      expect(ctx.host, equals('h'));
      expect(ctx.port, equals(9000));
      expect(ctx.connId, equals(3));
      expect(ctx.options.username, equals('u'));
    });
  });
}
