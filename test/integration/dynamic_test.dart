// Dynamic — a schema-on-read union (ClickHouse 24+), experimental on some
// servers. Both decode and (v1) encode round-trip.
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  setUpAll(() async => requireServer());

  test('Dynamic round-trips mixed scalars via a batch insert', () async {
    final conn = await getNativeConnection(
        settings: {'allow_experimental_dynamic_type': 1});
    try {
      await conn.exec('DROP TABLE IF EXISTS test_dynamic');
      await conn.exec('CREATE TABLE test_dynamic (id UInt32, d Dynamic) '
          'ENGINE = MergeTree ORDER BY id');
      final batch = await conn.prepareBatch('INSERT INTO test_dynamic');
      batch.addRow([1, 'text']);
      batch.addRow([2, 123]);
      batch.addRow([3, null]);
      await batch.send();

      final rows =
          await conn.query('SELECT id, d FROM test_dynamic ORDER BY id');
      final got = <Object?>[];
      while (await rows.next()) {
        got.add(rows.valueAt(1));
      }
      await rows.close();
      await conn.exec('DROP TABLE IF EXISTS test_dynamic');

      expect(got.length, equals(3));
      expect(got[0], equals('text'));
      expect(got[1].toString(), equals('123'));
      expect(got[2], isNull);
    } catch (e) {
      await conn.exec('DROP TABLE IF EXISTS test_dynamic').catchError((_) {});
      // Only tolerate the type being unavailable on this server; real decode/
      // encode regressions must fail the test.
      if (e.toString().contains('experimental') ||
          e.toString().contains('Unknown data type') ||
          e.toString().contains('UNKNOWN_TYPE')) {
        markTestSkipped('Dynamic type unavailable on this server: $e');
      } else {
        rethrow;
      }
    } finally {
      await conn.close();
    }
  });
}
