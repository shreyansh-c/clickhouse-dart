// Server-side {name:Type} parameter binding.
import 'package:clickhouse/clickhouse.dart';
import 'package:test/test.dart';

import '_support/test_env.dart';

void main() {
  late ClickHouseConnection conn;

  setUpAll(() async {
    await requireServer();
    conn = await getNativeConnection();
  });
  tearDownAll(() async => conn.close());

  test('String parameter', () async {
    final rows = await conn.query(
      'SELECT {name:String} AS greeting',
      parameters: {'name': 'hello world'},
    );
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals('hello world'));
    await rows.close();
  });

  Future<String> stringParam(String value) async {
    final rows = await conn.query(
      'SELECT {v:String} AS s',
      parameters: {'v': value},
    );
    await rows.next();
    final got = rows.valueAt(0) as String;
    await rows.close();
    return got;
  }

  test('backslash escaping makes the field dump lossless', () async {
    // The field dump must escape backslashes as well as quotes, otherwise the
    // server's quoted-string reader corrupts the value or leaves an unterminated
    // string. With correct escaping our dump exactly inverts that reader, so the
    // value the server sees is the caller's own string — and a doubled backslash
    // survives as a single literal backslash after the server's escaped-text pass
    // (ClickHouse reads String parameters in escaped format). Mirrors
    // clickhouse-go's fieldDumpEscaper.
    expect(await stringParam(r'a\\b'), equals(r'a\b'));
    expect(await stringParam(r'C:\\temp\\x'), equals(r'C:\temp\x'));
  });

  test('a single quote next to a backslash round-trips', () async {
    // Would corrupt the dump under quote-only escaping (the `\'` before the
    // closing quote escapes it, leaving the string unterminated).
    expect(await stringParam(r"it's a\path"), equals(r"it's a\path"));
  });

  test('UInt64 parameter in WHERE', () async {
    final rows = await conn.query(
      'SELECT number FROM system.numbers WHERE number = {n:UInt64} LIMIT 1',
      parameters: {'n': '42'},
    );
    expect(await rows.next(), isTrue);
    expect(rows.valueAt(0), equals(42));
    await rows.close();
  });
}
