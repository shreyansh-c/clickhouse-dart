// Verifies bind() output actually executes correctly on the server.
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

  Future<Object?> scalar(String sql) async {
    final rows = await conn.query(sql);
    await rows.next();
    final v = rows.valueAt(0);
    await rows.close();
    return v;
  }

  test('positional ? binding', () async {
    expect(await scalar(bind('SELECT ? + ?', [3, 4])), equals(7));
  });

  test('numeric \$N binding (reordered)', () async {
    final rows = await conn.query(bind(r'SELECT $2, $1', ['hello', 'world']));
    await rows.next();
    final a = rows.valueAt(0);
    final b = rows.valueAt(1);
    await rows.close();
    expect(a, equals('world'));
    expect(b, equals('hello'));
  });

  test('named @name binding', () async {
    expect(await scalar(bind('SELECT @x * @y', {'x': 6, 'y': 7})), equals(42));
  });

  test('single-quote inside a string arg is escaped', () async {
    expect(await scalar(bind('SELECT ?', ["it's"])), equals("it's"));
  });

  test('finite double binds as a typed Float literal', () async {
    // The bare literal 1.0 keeps its decimal point, so the server types it as
    // Float, not Int. toFloat64 round-trips it exactly.
    expect(await scalar(bind('SELECT toFloat64(?)', [1.0])), equals(1.0));
    expect(await scalar(bind('SELECT ?', [3.5])), equals(3.5));
  });

  test('NaN / +Inf / -Inf bind via the CAST form the server accepts', () async {
    // Regression: Dart renders these as "NaN"/"Infinity", which the server
    // rejects as SQL literals. formatValue must emit cast('nan'|'inf'|'-inf').
    final nan = await scalar(bind('SELECT ?', [double.nan]));
    expect((nan as num).isNaN, isTrue);
    expect(await scalar(bind('SELECT ?', [double.infinity])),
        equals(double.infinity));
    expect(await scalar(bind('SELECT ?', [double.negativeInfinity])),
        equals(double.negativeInfinity));
  });

  // ── A8: multi-row VALUES via a List<GroupSet> ───────────────────────────────
  group('multi-row VALUES (List<GroupSet>)', () {
    test('inserts several rows in one bound statement', () async {
      await withTable(
        conn,
        'bind_multirow',
        'CREATE TABLE bind_multirow (id UInt32, name String) '
            'ENGINE = MergeTree ORDER BY id',
        () async {
          final rows = [
            const GroupSet([1, 'alice']),
            const GroupSet([2, 'bob']),
            const GroupSet([3, 'carol']),
          ];
          // bind() renders the List<GroupSet> as `(1, 'alice'), (2, 'bob'), ...`.
          await conn.exec(
              bind('INSERT INTO bind_multirow (id, name) VALUES ?', [rows]));

          final out = await conn.selectAll(
            'SELECT id, name FROM bind_multirow ORDER BY id',
            (r) => (r['id'] as int, r['name'] as String),
          );
          expect(out, equals([(1, 'alice'), (2, 'bob'), (3, 'carol')]));
        },
      );
    });
  });

  // ── B4: DateTime binds carry an explicit UTC zone ───────────────────────────
  group('timezone-safe DateTime binding', () {
    // A bound DateTime must round-trip to the same instant even when the server
    // session runs in a non-UTC timezone. Without the explicit 'UTC' zone the
    // server would reinterpret the wall-clock string in its session tz.
    test('round-trips under a non-UTC session_timezone', () async {
      final instant = DateTime.utc(2024, 6, 1, 8, 30, 0);
      final rows = await conn.query(
        bind('SELECT toUnixTimestamp(?) AS ts', [instant]),
        settings: {'session_timezone': 'Asia/Kolkata'},
      );
      await rows.next();
      final ts = rows.get<int>(0);
      await rows.close();
      expect(ts, equals(instant.millisecondsSinceEpoch ~/ 1000));
    });

    test('DateTime64(ms) round-trips under a non-UTC session_timezone',
        () async {
      final instant = DateTime.utc(2024, 6, 1, 8, 30, 0, 123);
      final rows = await conn.query(
        bind('SELECT toUnixTimestamp64Milli(@ts) AS ts',
            [NamedDateValue('ts', instant, TimeUnit.milliseconds)]),
        settings: {'session_timezone': 'America/New_York'},
      );
      await rows.next();
      final ts = rows.get<int>(0);
      await rows.close();
      expect(ts, equals(instant.millisecondsSinceEpoch));
    });
  });
}
