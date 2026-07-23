# clickhouse

A native Dart driver for ClickHouse over the TCP binary protocol.

`clickhouse` is a pure-Dart client for querying ClickHouse, streaming
result rows, batch inserting data, pooling connections, compressing with
LZ4/LZ4HC/ZSTD, and reading/writing ClickHouse column types without going
through HTTP.

## Features

- Native TCP protocol on port `9000`
- Queries, exec statements, async inserts, and external tables
- Streaming `Rows` API with typed getters, scans, maps, and row records
- Batch inserts with row-wise, named, map, struct, and columnar append APIs, plus
  `appendRows` for client-side `INSERT … SELECT`
- Connection pooling with bounded open/idle connections and health checks
- Per-query settings, query parameters, client-side binding, query IDs, quotas,
  timeouts, timezone override, OpenTelemetry span, and external cancellation
- LZ4, LZ4HC, and native ZSTD compression (pluggable codecs for others)
- Custom-type marshaling (`ClickHouseValuer` / `ClickHouseScannable`)
- Progress, profile info, profile events, server logs, and structured errors
- Broad ClickHouse type support, including arrays, maps, tuples, nullable,
  low-cardinality, decimals, dates/times, UUID, IPv4/IPv6, enums, JSON,
  Dynamic, Variant, intervals, and geo types

## Installation

Add the package to your `pubspec.yaml`:

```yaml
dependencies:
  clickhouse: ^0.2.0
```

Then run:

```sh
dart pub get
```

## Quick Start

```dart
import 'package:clickhouse/clickhouse.dart';

Future<void> main() async {
  final conn = await ClickHouseConnection.connect(const ClickHouseOptions(
    host: 'localhost',
    port: 9000,
    database: 'default',
    username: 'default',
    password: '',
    compress: true,
  ));

  await conn.exec('''
    CREATE TABLE IF NOT EXISTS dart_demo (
      id UInt32,
      name String,
      score Float64
    ) ENGINE = MergeTree()
    ORDER BY id
  ''');

  final batch = await conn.prepareBatch('INSERT INTO dart_demo');
  batch.addRow([1, 'Alice', 9.5]);
  batch.addRow([2, 'Bob', 8.2]);
  await batch.send();

  final rows = await conn.query(
    'SELECT id, name, score FROM dart_demo ORDER BY id',
  );

  try {
    while (await rows.next()) {
      final id = rows.getByName<int>('id');
      final name = rows.getByName<String>('name');
      final score = rows.getByName<double>('score');
      print('$id $name $score');
    }
  } finally {
    await rows.close();
  }

  await conn.exec('DROP TABLE IF EXISTS dart_demo');
  await conn.close();
}
```

## Connection Options

Create a connection directly:

```dart
final conn = await ClickHouseConnection.connect(const ClickHouseOptions(
  host: 'localhost',
  port: 9000,
  database: 'default',
  username: 'default',
  password: '',
));
```

Or parse a DSN:

```dart
final options = ClickHouseOptions.fromDsn(
  'clickhouse://default@localhost:9000/default?compress=true',
);
final conn = await ClickHouseConnection.connect(options);
```

TLS is enabled with `secure: true` or the `clickhouses://` DSN scheme.

## Querying

`query` returns streaming `Rows`. Always close rows if you do not fully drain the
result.

```dart
final rows = await conn.query(
  'SELECT number, toString(number) AS label FROM numbers(3)',
);

try {
  while (await rows.next()) {
    print(rows.toMap());
  }
} finally {
  await rows.close();
}
```

Useful row accessors:

```dart
final number = rows.getByName<int>('number');
final label = rows.tryGetByName<String>('label');
final pair = rows.row2<int, String>();
final map = rows.toMap();
```

For one-row and all-row helpers:

```dart
final row = await conn.queryRow('SELECT 1 AS value');

final values = await conn.selectAll(
  'SELECT number FROM numbers(5)',
  (row) => row['number'] as int,
);
```

## Inserts

Use batches for inserts:

```dart
final batch = await conn.prepareBatch('INSERT INTO events');
batch.addRow([1, 'created']);
batch.appendFromMap({'id': 2, 'name': 'updated'});
await batch.send();
```

Columnar append is also supported:

```dart
final batch = await conn.prepareBatch('INSERT INTO events');
batch.columnByName('id').appendSlice([1, 2, 3]);
batch.columnByName('name').appendSlice(['a', 'b', 'c']);
await batch.send();
```

For fire-and-forget style inserts:

```dart
await conn.asyncInsert(
  "INSERT INTO events VALUES (1, 'created')",
  wait: true,
);
```

## Connection Pooling

```dart
final pool = ClickHousePool(
  options: const ClickHouseOptions(host: 'localhost'),
  maxOpen: 10,
  maxIdle: 5,
);

final rows = await pool.query('SELECT version()');
await rows.close();

await pool.close();
```

The pool exposes `query`, `exec`, `asyncInsert`, `prepareBatch`, `ping`, and
`serverVersion`.

## Settings and Parameters

Per-query settings:

```dart
final rows = await conn.query(
  'SELECT number FROM system.numbers LIMIT 10',
  settings: {
    'max_result_rows': 5,
    'result_overflow_mode': 'break',
  },
);
await rows.close();
```

Use `ImportantSetting` for normal ClickHouse settings and `CustomSetting` for
settings that should be forwarded without server validation.

Server-side query parameters:

```dart
final rows = await conn.query(
  'SELECT {name:String} AS name',
  parameters: {'name': 'Alice'},
);
await rows.close();
```

Client-side binding is also available:

```dart
final sql = bind(
  'SELECT * FROM users WHERE id = ? AND status = @status',
  [42, const NamedValue('status', 'active')],
);
```

## External Tables

```dart
final ids = ExternalTable('ids')
  ..addColumn('id', 'UInt32')
  ..addRow([1])
  ..addRow([2]);

final rows = await conn.query(
  'SELECT id FROM ids ORDER BY id',
  externalTables: [ids],
);
await rows.close();
```

## Observability

Callbacks are available for server progress, profile info, profile events, and
logs:

```dart
final rows = await conn.query(
  'SELECT sum(number) FROM numbers(1000000)',
  onProgress: (progress) => print(progress.rows),
  onLog: (logs) => logs.forEach((log) => print(log.text)),
);
await rows.close();
```

ClickHouse server exceptions are surfaced as `ClickHouseException` with a code,
name, message, stack trace, and nested cause when available.

## Compression

Enable compression with `compress: true`; the method defaults to LZ4 and can be
set explicitly to `lz4`, `lz4hc`, or `zstd`:

```dart
final conn = await ClickHouseConnection.connect(const ClickHouseOptions(
  host: 'localhost',
  compress: true,
  compressionMethod: CompressionMethod.zstd,
));
```

LZ4, LZ4HC, and ZSTD are all implemented natively (no external dependency). ZSTD
decodes real server (libzstd) frames; its built-in encoder emits valid frames,
so use LZ4HC when you want the highest send-side ratio. A `registerCodec` hook
lets you override ZSTD (for example, with an FFI libzstd) or add other methods.

## Per-query Controls

`query()` and `exec()` accept per-query overrides:

```dart
final cancel = Completer<void>();
final rows = await conn.query(
  'SELECT toDateTime(now()) AS t',
  timezone: 'Asia/Kolkata',        // decode DateTime columns in this zone
  traceId: '00112233445566778899aabbccddeeff', // OpenTelemetry span
  spanId: '0123456789abcdef',
  cancelTrigger: cancel.future,    // complete to abort the in-flight query
);
await rows.close();
```

## Custom Types

Types can marshal themselves to and from column values:

```dart
class Money implements ClickHouseValuer, ClickHouseScannable {
  int cents;
  Money(this.cents);
  @override
  Object? toClickHouseValue() => cents;          // write
  @override
  void scanClickHouse(Object? v) => cents = v as int; // read
}

batch.addRow([1, Money(1999)]);                  // Valuer unwrapped on append
final m = rows.scanIntoByName('price', Money(0)); // Scannable filled on read
```
