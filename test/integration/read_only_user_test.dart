// A read-only user can SELECT but not INSERT; the driver surfaces the server's
// permission error as a ClickHouseException.
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  late ClickHouseConnection admin;

  setUpAll(() async {
    await requireServer();
    admin = await getNativeConnection();
  });
  tearDownAll(() async => admin.close());

  test('read-only user: SELECT allowed, INSERT rejected', () async {
    const user = 'dart_readonly_user';
    const pass = 'ro_pw';
    // Requires ACCESS MANAGEMENT on the admin user — skip cleanly if absent.
    try {
      await admin.exec('DROP TABLE IF EXISTS test_readonly_user');
      await admin.exec('CREATE TABLE test_readonly_user (Col1 UInt8) '
          'ENGINE MergeTree() ORDER BY tuple()');
      await admin.exec('INSERT INTO test_readonly_user VALUES (5)');
      await admin.exec('DROP USER IF EXISTS $user');
      await admin.exec("CREATE USER $user IDENTIFIED WITH plaintext_password "
          "BY '$pass' SETTINGS readonly = 1");
      await admin.exec('GRANT SELECT ON $testDatabase.* TO $user');
    } on ClickHouseException catch (e) {
      await admin.exec('DROP TABLE IF EXISTS test_readonly_user').catchError((_) {});
      markTestSkipped('access management unavailable: ${e.message}');
      return;
    }

    final roConn = await ClickHouseConnection.connect(ClickHouseOptions(
      host: testHost,
      port: testPort,
      database: testDatabase,
      username: user,
      password: pass,
    ));
    try {
      // SELECT is allowed.
      final rows =
          await roConn.query('SELECT sum(Col1) FROM test_readonly_user');
      await rows.next();
      final sum = rows.valueAt(0);
      await rows.close();
      expect(sum, equals(5));

      // INSERT is rejected for the read-only user.
      await expectLater(
        roConn.exec('INSERT INTO test_readonly_user VALUES (0)'),
        throwsA(isA<ClickHouseException>()),
      );
    } finally {
      await roConn.close();
      await admin.exec('DROP USER IF EXISTS $user').catchError((_) {});
      await admin.exec('DROP TABLE IF EXISTS test_readonly_user').catchError((_) {});
    }
  });
}
