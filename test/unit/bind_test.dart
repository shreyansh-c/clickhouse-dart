// Unit tests for client-side parameter binding.

import 'package:clickhouse/clickhouse.dart';
import 'package:test/test.dart';

void main() {
  // ─── formatValue ────────────────────────────────────────────────────────────

  group('formatValue', () {
    test('null → NULL', () => expect(formatValue(null), equals('NULL')));
    test('bool true → 1', () => expect(formatValue(true), equals('1')));
    test('bool false → 0', () => expect(formatValue(false), equals('0')));
    test('int', () => expect(formatValue(42), equals('42')));
    test('negative int', () => expect(formatValue(-7), equals('-7')));
    test('double', () => expect(formatValue(3.14), equals('3.14')));
    test('whole double keeps its decimal point (typed Float, not Int)',
        () => expect(formatValue(1.0), equals('1.0')));
    // Non-finite doubles have no bare SQL literal — Dart renders them as
    // "NaN"/"Infinity", which the server rejects. Emit the CAST form
    // ClickHouse accepts (mirrors clickhouse-go's formatFloat).
    test('NaN → cast(\'nan\', Float64)',
        () => expect(formatValue(double.nan), equals("cast('nan', 'Float64')")));
    test('+Infinity → cast(\'inf\', Float64)',
        () => expect(
            formatValue(double.infinity), equals("cast('inf', 'Float64')")));
    test('-Infinity → cast(\'-inf\', Float64)',
        () => expect(formatValue(double.negativeInfinity),
            equals("cast('-inf', 'Float64')")));
    test('string plain', () => expect(formatValue('hello'), equals("'hello'")));
    test('string with single quote', () {
      expect(formatValue("it's"), equals(r"'it\'s'"));
    });
    test('string with backslash', () {
      expect(formatValue(r'a\b'), equals(r"'a\\b'"));
    });
    test('DateTime UTC → toDateTime literal carries an explicit UTC zone', () {
      final dt = DateTime.utc(2024, 3, 15, 10, 30, 0);
      expect(formatValue(dt), equals("toDateTime('2024-03-15 10:30:00', 'UTC')"));
    });
    test('a local DateTime is converted to UTC before formatting', () {
      // Whatever the host tz, the rendered literal is the UTC instant + 'UTC'.
      final local = DateTime(2024, 3, 15, 10, 30, 0); // local wall clock
      final utc = local.toUtc();
      final expected =
          "toDateTime('${utc.toIso8601String().replaceFirst('T', ' ').split('.').first}', 'UTC')";
      expect(formatValue(local), equals(expected));
    });
    test('List of ints', () {
      expect(formatValue([1, 2, 3]), equals('[1, 2, 3]'));
    });
    test('List of strings', () {
      expect(formatValue(['a', 'b']), equals("['a', 'b']"));
    });
    test('Map → map(k, v) literal', () {
      expect(formatValue({'a': 1, 'b': 2}), equals("map('a', 1, 'b', 2)"));
    });
    test('GroupSet → parenthesised tuple', () {
      expect(formatValue(const GroupSet([1, 2, 3])), equals('(1, 2, 3)'));
    });
    test('ArraySet → square-bracket list', () {
      expect(formatValue(const ArraySet([1, 2])), equals('[1, 2]'));
    });
    test('List<GroupSet> → comma-joined tuples (no array brackets)', () {
      // The multi-row VALUES idiom: (1, 'a'), (2, 'b').
      final rows = [
        const GroupSet([1, 'a']),
        const GroupSet([2, 'b']),
      ];
      expect(formatValue(rows), equals("(1, 'a'), (2, 'b')"));
    });
    test('single-element List<GroupSet> → one tuple, still no brackets', () {
      expect(formatValue([const GroupSet([1, 2])]), equals('(1, 2)'));
    });
    test('a List that is NOT all GroupSet still renders as an array', () {
      expect(formatValue([const GroupSet([1]), 2]),
          equals('[(1), 2]'));
    });
  });

  // ─── positional binding ───────────────────────────────────────────────────

  group('bind positional (?)', () {
    test('single arg', () {
      expect(bind('SELECT ?', [42]), equals('SELECT 42'));
    });

    test('multiple args', () {
      expect(bind('SELECT ?, ?', [1, 'foo']),
          equals("SELECT 1, 'foo'"));
    });

    test('string escaping in bind', () {
      expect(bind("SELECT ?", ["it's"]), equals(r"SELECT 'it\'s'"));
    });

    test('? inside string literal is not replaced', () {
      expect(bind("SELECT '?', ?", [99]), equals("SELECT '?', 99"));
    });

    test('null arg', () {
      expect(bind('SELECT ?', [null]), equals('SELECT NULL'));
    });

    test('no args returns query unchanged', () {
      expect(bind('SELECT 1'), equals('SELECT 1'));
    });

    test('throws on too many positional args', () {
      expect(() => bind('SELECT ?', [1, 2]), throwsArgumentError);
    });

    test('throws on too few positional args', () {
      expect(() => bind('SELECT ?, ?', [1]), throwsArgumentError);
    });

    test('escaped \\? becomes literal ?', () {
      expect(bind(r'SELECT \?, ?', [42]), equals('SELECT ?, 42'));
    });
  });

  // ─── numeric binding ─────────────────────────────────────────────────────

  group('bind numeric (\$N)', () {
    test('single arg', () {
      expect(bind(r'SELECT $1', [42]), equals('SELECT 42'));
    });

    test('out-of-order usage', () {
      expect(bind(r'SELECT $2, $1', ['b', 'a']),
          equals("SELECT 'a', 'b'"));
    });

    test('repeated usage', () {
      expect(bind(r'SELECT $1 + $1', [5]), equals('SELECT 5 + 5'));
    });

    test('throws on out-of-range index', () {
      expect(() => bind(r'SELECT $2', [1]), throwsArgumentError);
    });
  });

  // ─── named binding ────────────────────────────────────────────────────────

  group('bind named (@name)', () {
    test('single named param', () {
      expect(bind('SELECT @v', {'v': 99}), equals('SELECT 99'));
    });

    test('multiple named params', () {
      expect(bind('SELECT @a + @b', {'a': 1, 'b': 2}),
          equals('SELECT 1 + 2'));
    });

    test('string named param', () {
      expect(bind('SELECT @s', {'s': 'hello'}), equals("SELECT 'hello'"));
    });

    test('@ inside single-quote string not replaced', () {
      expect(bind("SELECT '@v', @v", {'v': 1}), equals("SELECT '@v', 1"));
    });

    test('throws on missing named arg', () {
      expect(() => bind('SELECT @missing', {}), throwsArgumentError);
    });
  });

  // Placeholder-detection edge cases: a `?` is only a placeholder in "raw"
  // context, never inside identifiers, comments, or string literals.
  group('placeholder context edge cases', () {
    test('backtick-quoted identifier hides its ?', () {
      expect(bind('SELECT `a?b`, ?', [1]), equals('SELECT `a?b`, 1'));
    });

    test('nested block comments track depth', () {
      expect(bind('/* /* x ? */ y */ SELECT ?', [1]),
          equals('/* /* x ? */ y */ SELECT 1'));
    });

    test('# single-line comment hides its ?', () {
      expect(bind('SELECT ? # and ? here', [1]),
          equals('SELECT 1 # and ? here'));
    });

    test('#! single-line comment hides its ?', () {
      expect(bind('#! shebang ?\nSELECT ?', [1]),
          equals('#! shebang ?\nSELECT 1'));
    });

    test('doubled single-quote stays inside the string literal', () {
      expect(bind("SELECT 'O''Reilly ?', ?", [1]),
          equals("SELECT 'O''Reilly ?', 1"));
    });

    test('-- single-line comment hides its ?', () {
      expect(bind('SELECT ? -- trailing ?\n', [1]),
          equals('SELECT 1 -- trailing ?\n'));
    });

    test('doubled backtick stays inside the identifier', () {
      expect(bind('SELECT `a``?`, ?', [1]), equals('SELECT `a``?`, 1'));
    });

    test('double-quoted identifier hides its ?', () {
      expect(bind('SELECT "a?", ?', [1]), equals('SELECT "a?", 1'));
    });

    test('doubled double-quote stays inside the identifier', () {
      expect(bind('SELECT "a""?", ?', [1]), equals('SELECT "a""?", 1'));
    });
  });

  group('named-list args', () {
    test('a list of NamedValue binds by name', () {
      expect(bind('SELECT @x + @y', [NamedValue('x', 5), NamedValue('y', 3)]),
          equals('SELECT 5 + 3'));
    });

    test('NamedDateValue formats at each precision', () {
      final dt = DateTime.utc(2021, 1, 2, 3, 4, 5, 123, 456);
      expect(bind('SELECT @d', [NamedDateValue('d', dt)]),
          equals("SELECT toDateTime('2021-01-02 03:04:05', 'UTC')"));
      expect(
          bind('SELECT @d',
              [NamedDateValue('d', dt, TimeUnit.milliseconds)]),
          equals("SELECT toDateTime64('2021-01-02 03:04:05.123', 3, 'UTC')"));
      expect(
          bind('SELECT @d',
              [NamedDateValue('d', dt, TimeUnit.microseconds)]),
          equals("SELECT toDateTime64('2021-01-02 03:04:05.123456', 6, 'UTC')"));
      expect(
          bind('SELECT @d', [NamedDateValue('d', dt, TimeUnit.nanoseconds)]),
          equals("SELECT toDateTime64('2021-01-02 03:04:05.123456000', 9, 'UTC')"));
    });
  });

  group('formatValue extras', () {
    test('ClickHouseStringable uses its custom rendering', () {
      expect(formatValue(_Money(1.5)), equals('toDecimal64(1.5, 2)'));
    });

    test('an unknown type falls back to a quoted string', () {
      expect(formatValue(const Duration(seconds: 1)),
          equals("'0:00:01.000000'"));
    });
  });
}

class _Money implements ClickHouseStringable {
  final double amount;
  _Money(this.amount);
  @override
  String toClickHouseString() => 'toDecimal64($amount, 2)';
}
