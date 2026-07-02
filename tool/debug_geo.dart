import 'package:clickhouse_dart/clickhouse_dart.dart';

void main() async {
  final opts = ClickHouseOptions(
    host: 'localhost',
    port: 9000,
    database: 'default',
    username: 'default',
    password: '',
  );

  final conn = await ClickHouseConnection.connect(opts);
  print('Connected!');

  try {
    await conn.exec('CREATE TABLE IF NOT EXISTS _dart_debug_point (p Point) ENGINE = Memory');
    print('CREATE TABLE OK');
    
    await conn.exec("INSERT INTO _dart_debug_point VALUES ((3.14, 2.71))");
    print('INSERT OK');
    
    final rows = await conn.query('SELECT p FROM _dart_debug_point');
    print('QUERY OK, hasNext=${await rows.next()}');
    final p = rows.valueAt(0) as List;
    print('Point: $p');
    await rows.close();
    
    await conn.exec('DROP TABLE IF EXISTS _dart_debug_point');
    print('DROP TABLE OK');
  } catch (e, st) {
    print('ERROR: $e');
    print('STACK: $st');
  } finally {
    await conn.close();
  }
}
