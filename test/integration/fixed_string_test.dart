import 'dart:typed_data';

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

  test('FixedString(N) round-trips and null-pads', () async {
    await withTable(
      conn,
      'test_fs',
      'CREATE TABLE test_fs (s FixedString(6)) ENGINE = Memory',
      () async {
        final batch = await conn.prepareBatch('INSERT INTO test_fs');
        batch.addRow(['abc']); // shorter than 6 → server null-pads
        batch.addRow(['abcdef']); // exactly 6
        await batch.send();
        final rows = await conn.query('SELECT s FROM test_fs ORDER BY s');
        final got = <String>[];
        while (await rows.next()) {
          // FixedString(N) decodes to raw N bytes (Uint8List) — it may hold
          // binary data. Interpret as text and strip the null padding.
          final bytes = rows.valueAt(0) as Uint8List;
          got.add(String.fromCharCodes(bytes).replaceAll('\x00', ''));
        }
        await rows.close();
        expect(got, containsAll(<String>['abc', 'abcdef']));
        expect(got.length, equals(2));
      },
    );
  });
}
