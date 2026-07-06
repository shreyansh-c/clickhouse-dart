// per-query settings, CustomSetting,
// ImportantSetting.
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

  test('per-query settings are accepted (max_result_rows)', () async {
    final rows = await conn.query(
      'SELECT number FROM system.numbers LIMIT 10',
      settings: {'max_result_rows': 5, 'result_overflow_mode': 'break'},
    );
    int count = 0;
    while (await rows.next()) {
      count++;
    }
    await rows.close();
    expect(count, lessThanOrEqualTo(10));
  });

  test('CustomSetting is forwarded without validation', () async {
    final rows = await conn.query(
      'SELECT 1',
      settings: {'max_threads': const CustomSetting('2')},
    );
    expect(await rows.next(), isTrue);
    await rows.close();
  });

  test('ImportantSetting is accepted', () async {
    final rows = await conn.query(
      'SELECT 1',
      settings: {'max_threads': const ImportantSetting(2)},
    );
    expect(await rows.next(), isTrue);
    await rows.close();
  });

  test('disableProfileEvents is compatible with older servers', () async {
    final rows = await conn.query('SELECT 1', disableProfileEvents: true);
    expect(await rows.next(), isTrue);
    await rows.close();
  });
}
