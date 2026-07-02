// Interval* render as human strings ("3 Days", "1 Month", ...).
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  late ClickHouseConnection conn;

  setUpAll(() async {
    await requireServer();
    conn = await getNativeConnection();
  });
  tearDownAll(() async => conn.close());

  Future<Object?> scalar(String sql) async {
    final rows = await conn.query(sql);
    await rows.next();
    final v = rows.valueAt(0);
    await rows.close();
    return v;
  }

  test('IntervalDay plural / singular', () async {
    expect(await scalar('SELECT toIntervalDay(3) AS v'), equals('3 Days'));
    expect(await scalar('SELECT toIntervalDay(1) AS v'), equals('1 Day'));
  });

  test('IntervalMonth / Year / Hour', () async {
    expect(await scalar('SELECT toIntervalMonth(6) AS v'), equals('6 Months'));
    expect(await scalar('SELECT toIntervalYear(2) AS v'), equals('2 Years'));
    expect(await scalar('SELECT toIntervalHour(5) AS v'), equals('5 Hours'));
  });
}
