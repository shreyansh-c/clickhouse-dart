// Unit tests for PoolStats (no server).
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

void main() {
  test('PoolStats exposes all four counts + maxIdle', () {
    const s = PoolStats(open: 1, idle: 0, maxOpen: 10, maxIdle: 5, waiters: 0);
    expect(s.open, equals(1));
    expect(s.idle, equals(0));
    expect(s.maxOpen, equals(10));
    expect(s.maxIdle, equals(5));
    expect(s.toString(), contains('maxIdle=5'));
  });
}
