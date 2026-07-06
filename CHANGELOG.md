# Changelog

All notable changes to this project are documented here. The format is based on
[Keep a Changelog](https://keepachangelog.com/), and this project adheres to
[Semantic Versioning](https://semver.org/).

## 0.1.1

### Changed
- Enable automated publishing to pub.dev from GitHub Actions trusted publishing.

## 0.1.0

Initial release. A pure-Dart ClickHouse driver speaking the native TCP
binary protocol (port 9000). Validated against ClickHouse 24.3, 25.1, and 26.6.

### Connection & pooling
- `ClickHouseConnection` — TCP dial, handshake, protocol-revision negotiation.
- `ClickHousePool` — bounded pool with `maxOpen`/`maxIdle`, lifetime and idle
  eviction, wait timeout, health checks, and `PoolStats`.
- Multiple addresses with `ConnOpenStrategy` (in-order / round-robin / random).
- TLS (`secure`, `skipVerify`, `tlsServerName`) and a custom `dial` hook for
  SSH tunnels, unix sockets, proxies, or instrumentation.
- JWT authentication via a `getJwt` callback.
- DSN parsing: `ClickHouseOptions.fromDsn('clickhouse://user@host:9000/db?...')`.

### Queries & inserts
- `query()`, `exec()`, `asyncInsert()`, and streaming `Rows`
  (`next`, `valueAt`, `valueByName`, `scan`, `toMap`, `scanStruct`, `columnTypes`,
  `totals`).
- Batch inserts: `prepareBatch()` → `addRow` / `appendFromMap` / `appendStruct` /
  columnar `column(i).append*`, with `send`, `flush`, `abort`, `close`.
- Batch pool options: `releaseConnection` (free the connection until `send()`)
  and `closeOnFlush`.
- Per-query `queryId`, `quotaKey`, `settings` (with `ImportantSetting` /
  `CustomSetting`), server-side `{name:Type}` parameters, and a full-lifecycle
  `timeout` that cancels the query.
- Client-side binding: `bind()` with positional `?`, numeric `$N`, and named
  `@name` placeholders (backtick / comment / string-literal aware).
- External (temporary) tables alongside a query.

### Column types
String, FixedString, Int8/16/32/64/128/256, UInt8/16/32/64/128/256,
Float32/64, BFloat16, Bool, Date, Date32, DateTime, DateTime64 (timezone-aware,
DST-correct via `package:timezone`), Time, Time64, UUID, Decimal(32/64/128/256),
IPv4, IPv6, Enum8/16 (name-mapped), Array, Tuple, Map, Nested, Nullable,
LowCardinality, Variant, Dynamic (v1 + v3), JSON (string + object modes),
SimpleAggregateFunction, Nothing, all Interval kinds, and the geo types
(Point, Ring, LineString, MultiLineString, Polygon, MultiPolygon).

### Compression
- LZ4 and LZ4HC with ClickHouse CityHash128 frame checksums.
- Pluggable `Codec` interface (`registerCodec`) for ZSTD and others.

### Observability
- Callbacks for progress, profile info, profile events, and server logs.
- Structured `logger` hook and OpenTelemetry trace-context propagation.
- Structured errors: `ClickHouseException` with `ClickHouseErrorCode`, plus
  `OpError`, `ColumnConverterError`, `BlockError`, and `Err*` sentinels.

### Notes
- Native TCP transport only (no HTTP). ZSTD ships as a pluggable codec seam
  rather than a bundled dependency. Struct mapping uses closures
  (`appendStruct` / `scanStruct`) instead of runtime reflection.
