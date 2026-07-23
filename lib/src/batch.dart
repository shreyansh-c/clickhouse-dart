// ClickHouseBatch accumulates rows and sends them as one or more INSERT blocks.
//
// Lifecycle:
//   prepareBatch → addRow / column().appendRow / appendFromMap / appendStruct
//                → (flush?) ... → send() | abort()
//
// `send()`  emits the buffered block + the empty terminator, drains server response.
// `flush()` emits the buffered block but does NOT terminate the INSERT; rows can
// continue to be appended (large/streaming inserts).

import 'column/column.dart';
import 'errors.dart';
import 'marshal.dart';
import 'protocol/block.dart';
import 'rows.dart';

// Named wraps a value with a column name for name-based batch inserts.
// Usage: batch.addRow([Named('id', 1), Named('name', 'Alice')]);
class Named {
  final String name;
  final Object? value;
  const Named(this.name, this.value);
}

// Top-level factory so connection.dart can create batches without a circular import.
ClickHouseBatch createBatch(
  Block schema,
  Future<void> Function() commitFn,
  void Function() onRelease, {
  Future<void> Function()? flushFn,
  Future<void> Function()? abortFn,
  bool closeOnFlush = false,
}) =>
    ClickHouseBatch._(
        schema, commitFn, flushFn, onRelease, abortFn, closeOnFlush);

// A view of a single column in a batch, allowing per-column value appends.
class BatchColumn {
  final Column<Object?> _col;
  final ClickHouseBatch _batch;

  BatchColumn._(this._col, this._batch);

  // Appends a single value to this column. A [ClickHouseValuer] is unwrapped to
  // its column-native value first.
  void appendRow(Object? value) {
    if (_batch._sent) throw ErrBatchAlreadySent();
    _col.addValue(unwrapClickHouseValue(value));
  }

  // Bulk-append a list of values to this column.
  void appendSlice(List<Object?> values) {
    if (_batch._sent) throw ErrBatchAlreadySent();
    for (final v in values) {
      _col.addValue(unwrapClickHouseValue(v));
    }
  }

  // Current row count in this column. Useful for verifying balance during
  // partial flushes.
  int get rowCount => _col.rowCount;
}

class ClickHouseBatch {
  final Block _block;
  final Future<void> Function() _commitFn;
  final Future<void> Function()? _flushFn;
  final void Function() _onRelease;
  final Future<void> Function()? _abortFn;
  final bool _closeOnFlush;
  bool _sent = false;

  ClickHouseBatch._(this._block, this._commitFn, this._flushFn, this._onRelease,
      this._abortFn, this._closeOnFlush);

  int get rows => _block.rows;
  int get columnCount => _block.columns.length;
  List<String> get columnNames => _block.columnNames;

  bool get isSent => _sent;

  // Returns a per-column view for column-oriented inserts.
  BatchColumn column(int i) {
    if (i < 0 || i >= _block.columns.length) {
      throw RangeError.index(i, _block.columns, 'columns',
          'Column index out of range', _block.columns.length);
    }
    return BatchColumn._(_block.columns[i], this);
  }

  // Lookup a column by name.
  BatchColumn columnByName(String name) {
    final idx = _block.columnNames.indexOf(name);
    if (idx < 0) {
      throw ArgumentError('Batch has no column named "$name"');
    }
    return BatchColumn._(_block.columns[idx], this);
  }

  // Appends one row. [values] may be positional or Named wrappers.
  void addRow(List<Object?> values) {
    if (_sent) throw ErrBatchAlreadySent();
    if (values.isNotEmpty && values.first is Named) {
      final map = <String, Object?>{};
      for (final v in values) {
        if (v is Named) map[v.name] = v.value;
      }
      return appendFromMap(map);
    }
    if (values.length != _block.columns.length) {
      throw ArgumentError(
          'Expected ${_block.columns.length} column values, got ${values.length}');
    }
    for (int i = 0; i < values.length; i++) {
      _block.columns[i].addValue(unwrapClickHouseValue(values[i]));
    }
  }

  // Appends a row from a Map<String, Object?>, keyed by column name.
  // Missing columns default to null; extra keys are ignored.
  void appendFromMap(Map<String, Object?> map) {
    if (_sent) throw ErrBatchAlreadySent();
    for (int i = 0; i < _block.columns.length; i++) {
      _block.columns[i].addValue(unwrapClickHouseValue(map[columnNames[i]]));
    }
  }

  // Append a row from a typed object via a user-supplied toMap function.
  void appendStruct<T>(T obj, Map<String, Object?> Function(T) toMap) {
    appendFromMap(toMap(obj));
  }

  // Appends every remaining row of [source] into this batch, matching columns
  // by position — the Dart analogue of clickhouse-go's experimental
  // `Batch.Append(rows)` (`appendRowsBlocks`), i.e. a client-side
  // `INSERT INTO dst SELECT ... FROM src`. The source query's projection must
  // line up (count + order) with this batch's columns.
  //
  // [flushEvery] > 0 flushes the batch every N appended rows to bound memory on
  // large copies (requires a flushable batch; a no-op otherwise). Returns the
  // number of rows appended. The [source] is always fully drained and closed,
  // even on error.
  Future<int> appendRows(Rows source, {int flushEvery = 0}) async {
    if (_sent) throw ErrBatchAlreadySent();
    var n = 0;
    try {
      while (await source.next()) {
        addRow(source.currentRow);
        n++;
        if (flushEvery > 0 && n % flushEvery == 0 && _flushFn != null) {
          await flush();
        }
      }
    } finally {
      await source.close();
    }
    return n;
  }

  // Sends the accumulated rows to ClickHouse and releases the connection.
  Future<void> send() async {
    if (_sent) throw ErrBatchAlreadySent();
    _sent = true;
    try {
      await _commitFn();
    } finally {
      _onRelease();
    }
  }

  // Emits the currently buffered block to the server WITHOUT closing the
  // INSERT. Resets the block so further rows can be appended. Throws if the
  // underlying connection does not support flush (no flushFn provided).
  Future<void> flush() async {
    if (_sent) throw ErrBatchAlreadySent();
    // closeOnFlush: emit the buffered rows, terminate the INSERT and release
    // the connection — the batch is finished.
    if (_closeOnFlush) {
      _sent = true;
      try {
        await _commitFn();
      } finally {
        _onRelease();
      }
      return;
    }
    if (_flushFn == null) {
      throw StateError(
          'Batch.flush(): underlying connection does not support flush');
    }
    await _flushFn();
    // Reset block columns so the next batch of rows starts fresh.
    for (final col in _block.columns) {
      col.reset();
    }
  }

  // Discards accumulated rows and cleanly terminates the server-side INSERT
  // (sends an empty terminator block → the server commits zero rows), leaving
  // the connection reusable.
  //
  // `prepareBatch` eagerly opens the INSERT on the wire, so simply dropping the
  // buffered rows would strand the connection mid-INSERT; [_abortFn] closes it
  // out. If the terminator write itself fails, the connection is already broken
  // and the caller/pool should discard it.
  Future<void> abort() async {
    if (_sent) return;
    _sent = true;
    try {
      final fn = _abortFn;
      if (fn != null) await fn();
    } finally {
      _onRelease();
    }
  }

  // batch in a sent state and releases the underlying connection so the pool
  // can re-issue it.
  Future<void> close() => abort();
}
