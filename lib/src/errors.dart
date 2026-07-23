// Structured exception types callers can match on with `e is OpError` etc.,
// rather than parsing generic message strings.

/// Common supertype for every error thrown by this driver. Catch
/// `ClickHouseError` to handle any driver-level failure uniformly.
abstract interface class ClickHouseError implements Exception {}

// OpError carries an operation name plus column context. Returned from
// operations that fail with column context (insert/append/scan).
class OpError implements ClickHouseError {
  final String op;
  final String columnName;
  final Object err;
  const OpError(this.op, this.columnName, this.err);

  @override
  String toString() => columnName.isEmpty
      ? 'clickhouse [$op]: $err'
      : 'clickhouse [$op]: $columnName: $err';
}

// ColumnConverterError — returned when a Dart value cannot be converted to the
// target ClickHouse column type. Carries the operation, a hint, and from/to types.
class ColumnConverterError implements ClickHouseError {
  final String op;
  final String hint;
  final String from;
  final String to;
  const ColumnConverterError({
    required this.op,
    this.hint = '',
    required this.from,
    required this.to,
  });

  @override
  String toString() {
    final base = 'clickhouse [$op]: converting $from to $to is not supported';
    return hint.isEmpty ? base : '$base. $hint';
  }
}

// BlockError.
// Wraps errors encountered while encoding/decoding a Block.
class BlockError implements ClickHouseError {
  final String op;
  final String columnName;
  final Object err;
  const BlockError(this.op, this.columnName, this.err);

  @override
  String toString() => columnName.isEmpty
      ? 'clickhouse [block-$op]: $err'
      : 'clickhouse [block-$op]: $columnName: $err';
}

// Sentinel exceptions for common driver-level error conditions.
// These are designed to be matched via `is`, so callers can write
// `catch (e) { if (e is ErrAcquireConnTimeout) { … } }`.
class ErrAcquireConnTimeout implements ClickHouseError {
  const ErrAcquireConnTimeout();
  @override
  String toString() => 'clickhouse: acquire connection timeout. '
      'You can increase the number of max open connection or the dial timeout';
}

class ErrConnectionClosed implements ClickHouseError {
  const ErrConnectionClosed();
  @override
  String toString() => 'clickhouse: connection is closed';
}

// Thrown by connect()/the pool when there is no usable address to dial — i.e.
// no `addresses` were configured and `host` is blank. Mirrors clickhouse-go's
// `ErrAcquireConnNoAddress`.
class ErrAcquireConnNoAddress implements ClickHouseError {
  const ErrAcquireConnNoAddress();
  @override
  String toString() => 'clickhouse: no valid address supplied';
}

// Batch sentinels extend StateError for backwards compat with code that
// expects a [StateError]; matchers like `throwsStateError` keep working.
class ErrBatchAlreadySent extends StateError implements ClickHouseError {
  ErrBatchAlreadySent() : super('clickhouse: batch has already been sent');
}

class ErrBatchInvalid extends StateError implements ClickHouseError {
  ErrBatchInvalid()
      : super('clickhouse: batch is invalid. check appended data is correct');
}

class ErrBatchNotSent extends StateError implements ClickHouseError {
  ErrBatchNotSent() : super('clickhouse: batch is not sent');
}

class ErrBindMixedParamsFormats implements ClickHouseError {
  const ErrBindMixedParamsFormats();
  @override
  String toString() =>
      'clickhouse [bind]: mixed named, numeric or positional parameters';
}

class ErrServerUnexpectedData implements ClickHouseError {
  const ErrServerUnexpectedData();
  @override
  String toString() => 'code: 101, message: Unexpected packet Data received from client';
}

class ErrUnsupportedServerRevision implements ClickHouseError {
  const ErrUnsupportedServerRevision();
  @override
  String toString() => 'clickhouse: unsupported server revision';
}

class BatchAbortedException implements ClickHouseError {
  const BatchAbortedException();
  @override
  String toString() => 'clickhouse: batch aborted';
}

// Thrown when an in-flight query/exec is aborted via an external cancellation
// trigger (the `cancelTrigger` future passed to query()/exec()). The connection
// is closed and must not be reused — this mirrors clickhouse-go closing the TCP
// socket when the caller's context is cancelled.
class QueryCancelledException implements ClickHouseError {
  const QueryCancelledException();
  @override
  String toString() => 'clickhouse: query cancelled';
}
