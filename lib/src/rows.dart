// Rows iterates over the result of a SELECT query.

import 'dart:async';
import 'package:meta/meta.dart';

import 'column/column.dart';
import 'marshal.dart';
import 'protocol/block.dart';

// Structured column metadata returned by [Rows.columnTypes].
@immutable
class ColumnType {
  final String name;
  final String databaseTypeName; // e.g. "Nullable(DateTime64(3, 'UTC'))"
  final bool nullable;
  final int? precision;
  final int? scale;
  // The Dart type this column's values decode to (e.g. `int`, `String`,
  // `DateTime`; `Object?` for composites/nullable). Mirrors clickhouse-go's
  // `ColumnType.ScanType()`.
  final Type scanType;

  const ColumnType({
    required this.name,
    required this.databaseTypeName,
    required this.nullable,
    this.scanType = Object,
    this.precision,
    this.scale,
  });
  @override
  bool operator ==(Object other) =>
      other is ColumnType &&
      name == other.name &&
      databaseTypeName == other.databaseTypeName &&
      nullable == other.nullable &&
      scanType == other.scanType &&
      precision == other.precision &&
      scale == other.scale;

  @override
  int get hashCode =>
      Object.hash(name, databaseTypeName, nullable, scanType, precision, scale);

  @override
  String toString() =>
      'ColumnType($name, $databaseTypeName, nullable=$nullable, '
      'scanType=$scanType, p=$precision, s=$scale)';
}

class Rows {
  final List<String> columnNames;
  final List<Column<Object?>> _firstBlockColumns;

  // Column-name → index map, built lazily from columnNames.
  late final Map<String, int> _nameIndex = {
    for (int i = 0; i < columnNames.length; i++) columnNames[i]: i,
  };

  Block _currentBlock;
  int _rowIndex = -1;
  final StreamIterator<Block> _it;
  bool _done = false;

  final Future<void>? _bgFuture;
  // Lazy provider for the totals block — populated by the connection in
  // response to a `WITH TOTALS` packet.
  final Block? Function()? _totalsBlockProvider;

  // Cleanup resources, released by [close] or — as a best-effort safety net —
  // when an abandoned Rows is garbage-collected via [_finalizer].
  late final _RowsResources _res;

  // Backstop for a Rows dropped without close(): releases the connection so it
  // isn't stranded. Finalizer callbacks are NOT guaranteed to run (Dart makes
  // no promise), so this is only a safety net — always call close() explicitly.
  static final Finalizer<_RowsResources> _finalizer =
      Finalizer((res) => res.release());

  Rows({
    required Block firstBlock,
    required Stream<Block> stream,
    Future<void>? bgFuture,
    void Function()? onClose,
    Block? Function()? totalsBlockProvider,
  })  : columnNames = firstBlock.columnNames,
        _firstBlockColumns = firstBlock.columns,
        _currentBlock = firstBlock,
        _it = StreamIterator(stream),
        _bgFuture = bgFuture,
        _totalsBlockProvider = totalsBlockProvider {
    _res = _RowsResources(_it, _bgFuture, onClose);
    _finalizer.attach(this, _res, detach: this);
  }

  void setOnClose(void Function() cb) => _res.onClose = cb;

  // True once the result has been fully consumed or [close]d. Used by the
  // connection to detect an abandoned (still-open) result before starting a
  // new operation on the same socket.
  bool get isClosed => _done;

  Future<bool> next() async {
    if (_done) return false;
    _rowIndex++;
    while (_rowIndex >= _currentBlock.rows) {
      if (!await _it.moveNext()) {
        _done = true;
        return false;
      }
      _currentBlock = _it.current;
      _rowIndex = 0;
    }
    return true;
  }

  // True if at least one row has been advanced to (i.e. `next()` returned true)
  // and the iterator hasn't been drained. Reports whether the *current* row
  // (after `next()`) is valid, rather than peeking ahead for available data.
  bool get hasData => !_done && _rowIndex >= 0 && _rowIndex < _currentBlock.rows;

  int _indexOf(String name) {
    final i = _nameIndex[name];
    if (i == null) throw ArgumentError('unknown column "$name"');
    return i;
  }

  // ── Untyped access (back-compat) ────────────────────────────────────────────

  Object? valueAt(int col) => _currentBlock.columns[col].valueAt(_rowIndex);

  Object? valueByName(String name) => valueAt(_indexOf(name));

  /// Map/List-style access: `row[0]` (by index) or `row['name']` (by name).
  /// Returns an untyped value — use [get] / [tryGet] for a typed result.
  Object? operator [](Object key) {
    if (key is int) return valueAt(key);
    if (key is String) return valueAt(_indexOf(key));
    throw ArgumentError(
        'Rows[] key must be an int index or String name, got ${key.runtimeType}');
  }

  // ── Typed access ────────────────────────────────────────────────────────────

  /// The value at column [col] cast to [T]. Throws if the value is null or not
  /// a [T]; use [tryGet] for nullable columns.
  T get<T>(int col) => valueAt(col) as T;

  /// The value at column [col] as a nullable [T] (null when the column is null).
  T? tryGet<T>(int col) => valueAt(col) as T?;

  /// The value of the named column cast to [T].
  T getByName<T>(String name) => get<T>(_indexOf(name));

  /// The value of the named column as a nullable [T].
  T? tryGetByName<T>(String name) => tryGet<T>(_indexOf(name));

  /// Reads the leading columns as a typed record, e.g.
  /// `final (id, name) = rows.row2<int, String>();`.
  (A, B) row2<A, B>() => (get<A>(0), get<B>(1));
  (A, B, C) row3<A, B, C>() => (get<A>(0), get<B>(1), get<C>(2));
  (A, B, C, D) row4<A, B, C, D>() =>
      (get<A>(0), get<B>(1), get<C>(2), get<D>(3));

  List<Object?> get currentRow => [
        for (int i = 0; i < _currentBlock.columns.length; i++)
          _currentBlock.columns[i].valueAt(_rowIndex),
      ];

  Map<String, Object?> toMap() => {
        for (int i = 0; i < columnNames.length; i++)
          columnNames[i]: _currentBlock.columns[i].valueAt(_rowIndex),
      };

  T scanStruct<T>(T Function(Map<String, Object?> row) factory) =>
      factory(toMap());

  /// Scans the value of column [col] into a [ClickHouseScannable] destination —
  /// the read-side analogue of Go's `sql.Scanner` (`rows.Scan(&dest)`). The
  /// destination absorbs the decoded value and is returned for chaining.
  S scanInto<S extends ClickHouseScannable>(int col, S dest) {
    dest.scanClickHouse(valueAt(col));
    return dest;
  }

  /// [scanInto] by column name.
  S scanIntoByName<S extends ClickHouseScannable>(String name, S dest) =>
      scanInto(_indexOf(name), dest);

  void scan(List<Object?> dest) {
    if (dest.length != columnNames.length) {
      throw ArgumentError(
          'scan: expected ${columnNames.length} destinations, got ${dest.length}');
    }
    for (int i = 0; i < dest.length; i++) {
      dest[i] = _currentBlock.columns[i].valueAt(_rowIndex);
    }
  }

  // WITH TOTALS — returns the row of the totals block, or null if the query
  // didn't include `WITH TOTALS`.
  Map<String, Object?>? get totals {
    final tb = _totalsBlockProvider?.call();
    if (tb == null || tb.rows == 0) return null;
    return {
      for (int i = 0; i < tb.columnNames.length; i++)
        tb.columnNames[i]: tb.columns[i].valueAt(0),
    };
  }

  // Structured column type metadata (name, database type name, nullability,
  // precision/scale) for each column in the result.
  List<ColumnType> get columnTypes {
    return [
      for (int i = 0; i < _firstBlockColumns.length; i++)
        _columnTypeOf(columnNames[i], _firstBlockColumns[i]),
    ];
  }

  static ColumnType _columnTypeOf(String name, Column<Object?> col) {
    final t = col.type;
    final nullable = t.startsWith('Nullable(');
    int? precision;
    int? scale;
    final dec = RegExp(r'Decimal\(\s*(\d+)\s*,\s*(\d+)\s*\)').firstMatch(t);
    if (dec != null) {
      precision = int.parse(dec.group(1)!);
      scale = int.parse(dec.group(2)!);
    } else {
      final dt = RegExp(r'DateTime64\(\s*(\d+)').firstMatch(t);
      if (dt != null) precision = int.parse(dt.group(1)!);
    }
    return ColumnType(
      name: name,
      databaseTypeName: t,
      nullable: nullable,
      scanType: col.scanType,
      precision: precision,
      scale: scale,
    );
  }

  Future<void> close() async {
    if (_done) return;
    _done = true;
    _finalizer.detach(this);
    await _res.release();
  }
}

// Holds the resources a [Rows] must release (its stream iterator, background
// packet-reader future, and connection-release callback). [release] is
// idempotent so it's safe to call from both close() and the GC finalizer.
class _RowsResources {
  final StreamIterator<Block> it;
  final Future<void>? bgFuture;
  void Function()? onClose;
  bool _released = false;

  _RowsResources(this.it, this.bgFuture, this.onClose);

  Future<void> release() async {
    if (_released) return;
    _released = true;
    await it.cancel();
    if (bgFuture != null) {
      await bgFuture!.catchError((_) {});
    }
    onClose?.call();
  }
}
