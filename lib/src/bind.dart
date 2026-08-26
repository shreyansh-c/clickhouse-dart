// Client-side parameter binding: interpolates args into SQL strings.
//
// Three forms are supported (mutually exclusive):
//   Positional:  SELECT ? + ?            args: [1, 2]
//   Numeric:     SELECT $1 + $2          args: [1, 2]
//   Named:       SELECT @a + @b          args: {'a': 1, 'b': 2}
//
// Quoted contexts (placeholders inside them are NOT substituted):
//   ' ... '   single-quoted string (`''` is an embedded `'`)
//   " ... "   double-quoted identifier (`""` is an embedded `"`)
//   ` ... `   backtick-quoted identifier (` `` ` is an embedded `` ` ``)
//   -- ...    line comment to end of line
//   # ...     line comment to end of line (ClickHouse-specific)
//   #! ...    line comment to end of line (ClickHouse shebang)
//   /* ... */ block comment (nested — ClickHouse nests them)

// ─── Wrappers ────────────────────────────────────────────────────────────────

// Named wraps a value with a SQL parameter name for `@name` binding.
class NamedValue {
  final String name;
  final Object? value;
  const NamedValue(this.name, this.value);
}

// Time-unit scale used by [NamedDateValue] formatting.
enum TimeUnit { seconds, milliseconds, microseconds, nanoseconds }

// DateNamed formats a [DateTime] at the requested sub-second precision.
class NamedDateValue {
  final String name;
  final DateTime value;
  final TimeUnit scale;
  const NamedDateValue(this.name, this.value, [this.scale = TimeUnit.seconds]);
}

// GroupSet renders as a parenthesised SQL tuple: `(v1, v2, ...)`.
class GroupSet {
  final List<Object?> values;
  const GroupSet(this.values);
}

// ArraySet renders as a SQL array literal: `[v1, v2, ...]`.
class ArraySet {
  final List<Object?> values;
  const ArraySet(this.values);
}

// Implement this on a custom type to control how it's bound into SQL.
abstract class ClickHouseStringable {
  String toClickHouseString();
}

// Internal wrapper for an already-rendered SQL fragment. Lets the named-bind
// path carry raw SQL (e.g. a `toDateTime64(...)` literal) through [formatValue]
// without it being quoted/escaped.
class _RawSql implements ClickHouseStringable {
  final String sql;
  const _RawSql(this.sql);
  @override
  String toClickHouseString() => sql;
}

// ─── Entry point ─────────────────────────────────────────────────────────────

// Bind args into [query] and return the interpolated SQL string.
//
// [args] can be:
//   - A [Map<String, Object?>] for named binding (@name).
//   - A [List<Object?>] for positional (?) or numeric ($1) binding.
//   - A [List<NamedValue>] / [List<NamedDateValue>] for named binding.
//   - Omitted / null — returns [query] unchanged.
//
// Throws [ArgumentError] if there are unmatched placeholders.
String bind(String query, [Object? args]) {
  if (args == null) return query;
  if (args is Map<String, Object?>) return _bindNamed(query, args);
  if (args is List) {
    if (args.isEmpty) return query;
    // Detect named-style args (list of NamedValue/NamedDateValue).
    if (args.every((v) => v is NamedValue || v is NamedDateValue)) {
      final map = <String, Object?>{};
      for (final v in args) {
        if (v is NamedValue) {
          map[v.name] = v.value;
        } else if (v is NamedDateValue) {
          // Pre-rendered date SQL; wrap it so _bindNamed inserts it verbatim
          // (via formatValue's ClickHouseStringable path) instead of quoting it.
          map[v.name] = _RawSql(_formatNamedDateValue(v));
        }
      }
      return _bindNamed(query, map);
    }
    if (_hasNumeric(query)) return _bindNumeric(query, args);
    return _bindPositional(query, args);
  }
  throw ArgumentError('bind: args must be a List or Map<String, Object?>');
}

// ─── formatValue ─────────────────────────────────────────────────────────────

// Format a single value as a SQL literal.
String formatValue(Object? v) {
  if (v == null) return 'NULL';
  if (v is bool) return v ? '1' : '0';
  if (v is int) return v.toString();
  if (v is double) {
    // Non-finite floats have no SQL literal form — Dart renders them as
    // "NaN"/"Infinity"/"-Infinity", none of which the server parses. Emit the
    // CAST form ClickHouse accepts (mirrors clickhouse-go's formatFloat). Finite
    // doubles keep their `toString()`, which already carries a decimal point or
    // exponent so the server types them as Float, not Int.
    if (v.isNaN) return "cast('nan', 'Float64')";
    if (v == double.infinity) return "cast('inf', 'Float64')";
    if (v == double.negativeInfinity) return "cast('-inf', 'Float64')";
    return v.toString();
  }
  if (v is BigInt) return v.toString();
  if (v is DateTime) {
    final s = v.toUtc().toIso8601String().replaceFirst('T', ' ').split('.').first;
    // Emit an explicit 'UTC' timezone. `toDateTime('<str>')` without a zone is
    // parsed by the server in its *session* timezone, so a bare UTC wall-clock
    // string would be misread whenever the server tz isn't UTC. Tagging 'UTC'
    // makes the literal unambiguous (mirrors clickhouse-go's explicit-tz bind).
    return "toDateTime('$s', 'UTC')";
  }
  if (v is String) {
    final escaped = v.replaceAll('\\', '\\\\').replaceAll("'", "\\'");
    return "'$escaped'";
  }
  if (v is ClickHouseStringable) {
    return v.toClickHouseString();
  }
  if (v is GroupSet) {
    return '(${v.values.map(formatValue).join(', ')})';
  }
  if (v is ArraySet) {
    return '[${v.values.map(formatValue).join(', ')}]';
  }
  // A List of GroupSet renders as comma-joined tuples with NO surrounding array
  // brackets — the idiom for multi-row `INSERT ... VALUES (?,?),(?,?)`. Mirrors
  // clickhouse-go's special case for `[]GroupSet`. Must be checked before the
  // generic List branch, which would otherwise wrap it in `[...]`.
  if (v is List && v.isNotEmpty && v.every((e) => e is GroupSet)) {
    return v.map(formatValue).join(', ');
  }
  if (v is List) {
    return '[${v.map(formatValue).join(', ')}]';
  }
  if (v is Map) {
    final items = <String>[];
    for (final e in v.entries) {
      items.add(formatValue(e.key));
      items.add(formatValue(e.value));
    }
    return 'map(${items.join(', ')})';
  }
  // Fallback: treat as string.
  final s = v.toString();
  final escaped = s.replaceAll('\\', '\\\\').replaceAll("'", "\\'");
  return "'$escaped'";
}

String _formatNamedDateValue(NamedDateValue v) {
  final ts = v.value.toUtc();
  final iso = ts.toIso8601String().replaceFirst('T', ' ');
  // Values are converted to UTC above, so every literal carries an explicit
  // 'UTC' zone — otherwise the server would reinterpret the wall-clock string in
  // its session timezone. Matches formatValue()'s DateTime handling.
  switch (v.scale) {
    case TimeUnit.seconds:
      final s = iso.split('.').first;
      return "toDateTime('$s', 'UTC')";
    case TimeUnit.milliseconds:
      final s = iso.split('.').first;
      final ms = ts.millisecond.toString().padLeft(3, '0');
      return "toDateTime64('$s.$ms', 3, 'UTC')";
    case TimeUnit.microseconds:
      final s = iso.split('.').first;
      final us = (ts.millisecond * 1000 + ts.microsecond)
          .toString()
          .padLeft(6, '0');
      return "toDateTime64('$s.$us', 6, 'UTC')";
    case TimeUnit.nanoseconds:
      final s = iso.split('.').first;
      final us = (ts.millisecond * 1000 + ts.microsecond)
          .toString()
          .padLeft(6, '0');
      // Dart has no sub-microsecond precision — pad nanos with three zeros.
      return "toDateTime64('$s.${us}000', 9, 'UTC')";
  }
}

// ─── Quote / comment state machine ───────────────────────────────────────────

class _State {
  bool inSingle = false;
  bool inDouble = false;
  bool inBacktick = false;
  bool inLineComment = false;
  int blockCommentDepth = 0;

  bool get inAnyProtected =>
      inSingle ||
      inDouble ||
      inBacktick ||
      inLineComment ||
      blockCommentDepth > 0;
  bool get inIdentifierOrComment =>
      inBacktick ||
      inDouble ||
      inLineComment ||
      blockCommentDepth > 0;

  /// Advance state by consuming the byte at [pos] in [query]. Returns the new
  /// position the caller should continue from (may be pos+1 if a two-byte
  /// token like `--`, `/*`, `*/`, or doubled quote was consumed).
  int update(String query, int pos) {
    final ch = query.codeUnitAt(pos);

    if (inLineComment) {
      if (ch == 0x0A) inLineComment = false; // '\n'
      return pos + 1;
    }
    if (blockCommentDepth > 0) {
      if (ch == 0x2F /* '/' */ &&
          pos + 1 < query.length &&
          query.codeUnitAt(pos + 1) == 0x2A /* '*' */) {
        blockCommentDepth++;
        return pos + 2;
      }
      if (ch == 0x2A /* '*' */ &&
          pos + 1 < query.length &&
          query.codeUnitAt(pos + 1) == 0x2F /* '/' */) {
        blockCommentDepth--;
        return pos + 2;
      }
      return pos + 1;
    }
    if (inBacktick) {
      if (ch == 0x60 /* '`' */ && !_isEscaped(query, pos)) {
        if (pos + 1 < query.length && query.codeUnitAt(pos + 1) == 0x60) {
          return pos + 2;
        }
        inBacktick = false;
      }
      return pos + 1;
    }
    if (inSingle) {
      if (ch == 0x27 /* "'" */ && !_isEscaped(query, pos)) {
        if (pos + 1 < query.length && query.codeUnitAt(pos + 1) == 0x27) {
          return pos + 2;
        }
        inSingle = false;
      }
      return pos + 1;
    }
    if (inDouble) {
      if (ch == 0x22 /* '"' */ && !_isEscaped(query, pos)) {
        if (pos + 1 < query.length && query.codeUnitAt(pos + 1) == 0x22) {
          return pos + 2;
        }
        inDouble = false;
      }
      return pos + 1;
    }
    // Raw context.
    if (_isEscaped(query, pos)) return pos + 1;
    if (ch == 0x60) {
      inBacktick = true;
      return pos + 1;
    }
    if (ch == 0x27) {
      inSingle = true;
      return pos + 1;
    }
    if (ch == 0x22) {
      inDouble = true;
      return pos + 1;
    }
    if (ch == 0x23 /* '#' */) {
      // '#' or '#!' starts a single-line comment.
      inLineComment = true;
      return pos + 1;
    }
    if (ch == 0x2D /* '-' */ &&
        pos + 1 < query.length &&
        query.codeUnitAt(pos + 1) == 0x2D) {
      inLineComment = true;
      return pos + 2;
    }
    if (ch == 0x2F /* '/' */ &&
        pos + 1 < query.length &&
        query.codeUnitAt(pos + 1) == 0x2A) {
      blockCommentDepth++;
      return pos + 2;
    }
    return pos + 1;
  }
}

bool _isEscaped(String query, int pos) {
  int backslashes = 0;
  for (int i = pos - 1; i >= 0; i--) {
    if (query.codeUnitAt(i) == 0x5C) {
      backslashes++;
    } else {
      break;
    }
  }
  return backslashes.isOdd;
}

bool _isDigit(int ch) => ch >= 0x30 && ch <= 0x39;
bool _isNameChar(int ch) =>
    ch == 0x5F || // '_'
    (ch >= 0x30 && ch <= 0x39) || // 0-9
    (ch >= 0x41 && ch <= 0x5A) || // A-Z
    (ch >= 0x61 && ch <= 0x7A); // a-z

// ─── Format detection ────────────────────────────────────────────────────────

// True if [query] contains numeric placeholders like $1 outside of any
// quoted/comment context.
bool _hasNumeric(String query) {
  final state = _State();
  int i = 0;
  while (i < query.length) {
    final ch = query.codeUnitAt(i);
    if (!state.inAnyProtected) {
      if (ch == 0x24 /* '$' */ &&
          i + 1 < query.length &&
          _isDigit(query.codeUnitAt(i + 1))) {
        return true;
      }
    }
    i = state.update(query, i);
  }
  return false;
}

// ─── Bind variants ───────────────────────────────────────────────────────────

String _bindPositional(String query, List args) {
  final buf = StringBuffer();
  final state = _State();
  int argIndex = 0;
  int lastCopy = 0;
  int i = 0;
  while (i < query.length) {
    final ch = query.codeUnitAt(i);
    if (ch == 0x3F /* '?' */) {
      if (state.inIdentifierOrComment) {
        // Pass through verbatim (including any preceding backslash).
        i++;
        continue;
      }
      // Escaped '\?' — drop backslash, emit '?' literally; applies to raw and
      // single-quoted-string contexts.
      if (i > 0 && query.codeUnitAt(i - 1) == 0x5C) {
        buf.write(query.substring(lastCopy, i - 1));
        buf.write('?');
        lastCopy = i + 1;
        i++;
        continue;
      }
      if (state.inSingle) {
        // Unescaped '?' inside a string literal is verbatim.
        i++;
        continue;
      }
      buf.write(query.substring(lastCopy, i));
      if (argIndex >= args.length) {
        throw ArgumentError(
            'bind: not enough positional args (need at least ${argIndex + 1}, got ${args.length})');
      }
      buf.write(formatValue(args[argIndex++]));
      lastCopy = i + 1;
      i++;
      continue;
    }
    i = state.update(query, i);
  }
  buf.write(query.substring(lastCopy));
  if (argIndex < args.length) {
    throw ArgumentError(
        'bind: too many positional args (${args.length} given, only $argIndex used)');
  }
  return buf.toString();
}

String _bindNumeric(String query, List args) {
  final buf = StringBuffer();
  final state = _State();
  int lastCopy = 0;
  int i = 0;
  while (i < query.length) {
    final ch = query.codeUnitAt(i);
    if (!state.inAnyProtected &&
        ch == 0x24 /* '$' */ &&
        i + 1 < query.length &&
        _isDigit(query.codeUnitAt(i + 1))) {
      int j = i + 1;
      while (j < query.length && _isDigit(query.codeUnitAt(j))) {
        j++;
      }
      final numStr = query.substring(i + 1, j);
      final idx = int.parse(numStr) - 1;
      if (idx < 0 || idx >= args.length) {
        throw ArgumentError(
            'bind: numeric param \$$numStr is out of range (have ${args.length} args)');
      }
      buf.write(query.substring(lastCopy, i));
      buf.write(formatValue(args[idx]));
      lastCopy = j;
      i = j;
      continue;
    }
    i = state.update(query, i);
  }
  buf.write(query.substring(lastCopy));
  return buf.toString();
}

String _bindNamed(String query, Map<String, Object?> args) {
  final buf = StringBuffer();
  final state = _State();
  int lastCopy = 0;
  int i = 0;
  while (i < query.length) {
    final ch = query.codeUnitAt(i);
    if (!state.inAnyProtected &&
        ch == 0x40 /* '@' */ &&
        i + 1 < query.length &&
        _isNameChar(query.codeUnitAt(i + 1))) {
      int j = i + 1;
      while (j < query.length && _isNameChar(query.codeUnitAt(j))) {
        j++;
      }
      final name = query.substring(i + 1, j);
      if (!args.containsKey(name)) {
        throw ArgumentError('bind: no value for named param "@$name"');
      }
      buf.write(query.substring(lastCopy, i));
      buf.write(formatValue(args[name]));
      lastCopy = j;
      i = j;
      continue;
    }
    i = state.update(query, i);
  }
  buf.write(query.substring(lastCopy));
  return buf.toString();
}
