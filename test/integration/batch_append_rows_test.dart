// A4: Batch.appendRows — pipe a query result straight into a batch INSERT
// (client-side `INSERT INTO dst SELECT ... FROM src`), the Dart analogue of
// clickhouse-go's experimental `Batch.Append(rows)` / appendRowsBlocks.
//
// The source query and the destination batch run on SEPARATE connections: a
// single native connection can only service one operation at a time, so a copy
// naturally uses two.
import 'package:clickhouse/clickhouse.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  late ClickHouseConnection src; // reads the source query
  late ClickHouseConnection dst; // holds the destination batch

  setUpAll(() async {
    await requireServer();
    src = await getNativeConnection();
    dst = await getNativeConnection();
  });
  tearDownAll(() async {
    await src.close();
    await dst.close();
  });

  Future<void> seed(String table, int rows) async {
    await src.exec('DROP TABLE IF EXISTS $table');
    await src.exec('CREATE TABLE $table (id UInt32, name String) '
        'ENGINE = MergeTree ORDER BY id');
    final batch = await src.prepareBatch('INSERT INTO $table');
    for (var i = 0; i < rows; i++) {
      batch.addRow([i, 'name-$i']);
    }
    await batch.send();
  }

  test('copies all rows from a source query into the batch', () async {
    await seed('copy_src', 250);
    await dst.exec('DROP TABLE IF EXISTS copy_dst');
    await dst.exec('CREATE TABLE copy_dst (id UInt32, name String) '
        'ENGINE = MergeTree ORDER BY id');

    final source =
        await src.query('SELECT id, name FROM copy_src ORDER BY id');
    final batch = await dst.prepareBatch('INSERT INTO copy_dst');
    final appended = await batch.appendRows(source);
    await batch.send();

    expect(appended, equals(250));

    // Destination is a faithful copy of the source.
    final check = await dst.queryRow(
        'SELECT count() AS c, sum(id) AS s FROM copy_dst');
    expect(check!['c'], equals(250));
    expect(check['s'], equals(250 * 249 ~/ 2));

    final firstName =
        await dst.queryRow("SELECT name FROM copy_dst WHERE id = 42");
    expect(firstName!['name'], equals('name-42'));

    await src.exec('DROP TABLE IF EXISTS copy_src');
    await dst.exec('DROP TABLE IF EXISTS copy_dst');
  });

  test('flushEvery bounds memory by flushing mid-copy', () async {
    await seed('copy_src2', 500);
    await dst.exec('DROP TABLE IF EXISTS copy_dst2');
    await dst.exec('CREATE TABLE copy_dst2 (id UInt32, name String) '
        'ENGINE = MergeTree ORDER BY id');

    final source =
        await src.query('SELECT id, name FROM copy_src2 ORDER BY id');
    final batch = await dst.prepareBatch('INSERT INTO copy_dst2');
    // Flush every 100 rows; the remaining buffered rows go out on send().
    final appended = await batch.appendRows(source, flushEvery: 100);
    await batch.send();

    expect(appended, equals(500));
    final c = await dst.queryRow('SELECT count() AS c FROM copy_dst2');
    expect(c!['c'], equals(500));

    await src.exec('DROP TABLE IF EXISTS copy_src2');
    await dst.exec('DROP TABLE IF EXISTS copy_dst2');
  });

  test('appendRows drains and closes the source even when empty', () async {
    await seed('copy_src3', 0);
    await dst.exec('DROP TABLE IF EXISTS copy_dst3');
    await dst.exec('CREATE TABLE copy_dst3 (id UInt32, name String) '
        'ENGINE = MergeTree ORDER BY id');

    final source = await src.query('SELECT id, name FROM copy_src3');
    final batch = await dst.prepareBatch('INSERT INTO copy_dst3');
    final appended = await batch.appendRows(source);
    await batch.send();

    expect(appended, equals(0));
    expect(source.isClosed, isTrue);
    final c = await dst.queryRow('SELECT count() AS c FROM copy_dst3');
    expect(c!['c'], equals(0));

    // The source connection is reusable after appendRows closed the Rows.
    final ok = await src.queryRow('SELECT 1 AS x');
    expect(ok!['x'], equals(1));

    await src.exec('DROP TABLE IF EXISTS copy_src3');
    await dst.exec('DROP TABLE IF EXISTS copy_dst3');
  });
}
