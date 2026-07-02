// Rows iterates over the result of a SELECT query.

import 'dart:async';

import 'column/column.dart';
import 'protocol/block.dart';

// Structured column metadata returned by [Rows.columnTypes].
class ColumnType {
  final String name;
  final String databaseTypeName; // e.g. "Nullable(DateTime64(3, 'UTC'))"
  final bool nullable;
  final int? precision;
  final int? scale;

  const ColumnType({
    required this.name,
    required this.databaseTypeName,
    required this.nullable,
    this.precision,
    this.scale,
  });

  @override
  String toString() =>
      'ColumnType($name, $databaseTypeName, nullable=$nullable, p=$precision, s=$scale)';
}

class Rows {
  final List<String> columnNames;
  final List<Column> _firstBlockColumns;

  // Column-name → index map, built lazily from columnNames.
  late final Map<String, int> _nameIndex = {
    for (int i = 0; i < columnNames.length; i++) columnNames[i]: i,
  };

  Block _currentBlock;
  int _rowIndex = -1;
  final StreamIterator<Block> _it;
  bool _done = false;
  void Function()? _onClose;

  final Future<void>? _bgFuture;
  // Lazy provider for the totals block — populated by the connection in
  // response to a `WITH TOTALS` packet.
  final Block? Function()? _totalsBlockProvider;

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
        _onClose = onClose,
        _totalsBlockProvider = totalsBlockProvider;

  void setOnClose(void Function() cb) => _onClose = cb;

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

  dynamic valueAt(int col) => _currentBlock.columns[col].valueAt(_rowIndex);

  dynamic valueByName(String name) {
    final i = _nameIndex[name];
    if (i == null) throw ArgumentError('unknown column "$name"');
    return valueAt(i);
  }

  List<dynamic> get currentRow => [
        for (int i = 0; i < _currentBlock.columns.length; i++)
          _currentBlock.columns[i].valueAt(_rowIndex),
      ];

  Map<String, dynamic> toMap() => {
        for (int i = 0; i < columnNames.length; i++)
          columnNames[i]: _currentBlock.columns[i].valueAt(_rowIndex),
      };

  T scanStruct<T>(T Function(Map<String, dynamic> row) factory) =>
      factory(toMap());

  void scan(List<dynamic> dest) {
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
  Map<String, dynamic>? get totals {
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

  static ColumnType _columnTypeOf(String name, Column col) {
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
      precision: precision,
      scale: scale,
    );
  }

  Future<void> close() async {
    if (_done) return;
    _done = true;
    await _it.cancel();
    if (_bgFuture != null) {
      await _bgFuture.catchError((_) {});
    }
    _onClose?.call();
  }
}
