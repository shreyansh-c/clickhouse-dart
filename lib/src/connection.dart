// TCP connection to ClickHouse native protocol (port 9000).

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:meta/meta.dart';

import 'batch.dart';
import 'bind.dart' as bind_lib;
import 'errors.dart';
import 'external_table.dart';
import 'protocol/block.dart';
import 'protocol/buffer.dart';
import 'protocol/constants.dart';
import 'protocol/exception.dart';
import 'protocol/handshake.dart';
import 'protocol/compression.dart';
import 'protocol/log.dart';
import 'protocol/profile_info.dart';
import 'protocol/table_columns.dart';
import 'protocol/progress.dart';
import 'protocol/query.dart';
import 'protocol/reader.dart';
import 'protocol/server_context.dart';
import 'protocol/server_version.dart';
import 'rows.dart';

// Connection-open strategy when multiple addresses are configured.
enum ConnOpenStrategy { inOrder, roundRobin, random }

// A logger callback. Levels: 'debug', 'info', 'warn', 'error'.
typedef ClickHouseLogger = void Function(
    String level, String message, Map<String, Object?>? attrs);

// JWT provider — invoked per connection.
typedef GetJwtFunc = Future<String> Function();

// Context handed to a [ClickHouseOptions.dialStrategy] dialer. Mirrors the
// richer information clickhouse-go's `DialStrategy` receives: a per-connection
// [connId], the resolved [host]/[port] being attempted, and the full [options].
@immutable
class DialContext {
  // Resolved address for this dial attempt.
  final String host;
  final int port;

  // Monotonically increasing id, unique per dialed connection in this isolate.
  // Analogous to clickhouse-go's connID (useful for round-robin / logging).
  final int connId;

  // The options the connection is being opened with (auth, TLS, timeouts, …).
  final ClickHouseOptions options;

  const DialContext({
    required this.host,
    required this.port,
    required this.connId,
    required this.options,
  });
}

// Richer custom dialer. Receives a [DialContext] (connection id + resolved
// address + options) and returns the transport socket. When set it takes
// precedence over [ClickHouseOptions.dial]. The strategy owns TLS.
typedef DialStrategy = Future<Socket> Function(DialContext ctx);

// Caller-supplied client identification, sent as the client name.
@immutable
class ClientInfo {
  // Products are emitted as "name/version" pairs joined with spaces.
  final List<({String name, String version})> products;
  // Free-form comment chunks emitted in parens.
  final List<String> comments;

  const ClientInfo({this.products = const [], this.comments = const []});
}

class ClickHouseOptions {
  // Primary address (kept for backwards compat). When [addresses] is non-empty
  // it overrides this single host/port.
  final String host;
  final int port;
  // Multiple addresses for failover / round-robin / random.
  final List<String> addresses;
  final ConnOpenStrategy connOpenStrategy;

  final String database;
  final String username;
  final String password;
  final bool secure;
  final bool skipVerify; // skip TLS certificate verification
  final String? tlsServerName;
  final bool compress;
  // Explicit compression method. When null and [compress]=true, defaults to
  // [CompressionMethod.lz4]. When [compress]=false, this is ignored.
  final CompressionMethod? compressionMethod;
  final Map<String, Object?> settings;
  final Duration? connectTimeout;
  final Duration? queryTimeout;
  final Duration? readTimeout;

  // Pool-side knobs surfaced via DSN parsing.
  final int? dsnMaxOpenConns;
  final int? dsnMaxIdleConns;
  final Duration? dsnConnMaxLifetime;
  final Duration? dsnMaxIdleConnLifetime;
  final int? dsnBlockBufferSize;
  final int? dsnMaxCompressionBuffer;
  final int? compressLevel;

  // Initial-query metadata + client info.
  final String initialUser;
  final String? initialAddress;
  final ClientInfo? clientInfo;
  final bool freeBufferOnRelease;

  // OpenTelemetry span context (optional).
  final String? traceId;
  final String? spanId;
  final String? traceState;
  final int? traceFlags;

  // JWT auth callback. When non-null, username is set to the JWT marker and
  // password to the JWT result.
  final GetJwtFunc? getJwt;

  // Logger callback.
  final ClickHouseLogger? logger;

  // Custom dialer. When set, the driver calls this to obtain the transport
  // socket instead of the default `Socket.connect` / `SecureSocket.connect`.
  // Use it for SSH tunnels, unix sockets, proxies, custom TLS, instrumentation,
  // or in-memory test sockets. The dialer owns TLS: when provided,
  // `secure`/`skipVerify` are its concern.
  final Future<Socket> Function(String host, int port)? dial;

  // Richer alternative to [dial]: receives a [DialContext] (connection id +
  // resolved address + options). Takes precedence over [dial] when both are set.
  final DialStrategy? dialStrategy;

  const ClickHouseOptions({
    this.host = 'localhost',
    this.port = 9000,
    this.addresses = const [],
    this.connOpenStrategy = ConnOpenStrategy.inOrder,
    this.database = 'default',
    this.username = 'default',
    this.password = '',
    this.secure = false,
    this.skipVerify = false,
    this.tlsServerName,
    this.compress = false,
    this.compressionMethod,
    this.settings = const {},
    this.connectTimeout,
    this.queryTimeout,
    this.readTimeout,
    this.dsnMaxOpenConns,
    this.dsnMaxIdleConns,
    this.dsnConnMaxLifetime,
    this.dsnMaxIdleConnLifetime,
    this.dsnBlockBufferSize,
    this.dsnMaxCompressionBuffer,
    this.compressLevel,
    this.initialUser = '',
    this.initialAddress,
    this.clientInfo,
    this.freeBufferOnRelease = false,
    this.traceId,
    this.spanId,
    this.traceState,
    this.traceFlags,
    this.getJwt,
    this.logger,
    this.dial,
    this.dialStrategy,
  });

  // Returns a copy with the given fields overridden. Non-nullable fields keep
  // their current value when omitted; nullable fields cannot be reset to null
  // through this method (pass a new value instead).
  ClickHouseOptions copyWith({
    String? host,
    int? port,
    List<String>? addresses,
    ConnOpenStrategy? connOpenStrategy,
    String? database,
    String? username,
    String? password,
    bool? secure,
    bool? skipVerify,
    String? tlsServerName,
    bool? compress,
    CompressionMethod? compressionMethod,
    Map<String, Object?>? settings,
    Duration? connectTimeout,
    Duration? queryTimeout,
    Duration? readTimeout,
    int? dsnMaxOpenConns,
    int? dsnMaxIdleConns,
    Duration? dsnConnMaxLifetime,
    Duration? dsnMaxIdleConnLifetime,
    int? dsnBlockBufferSize,
    int? dsnMaxCompressionBuffer,
    int? compressLevel,
    String? initialUser,
    String? initialAddress,
    ClientInfo? clientInfo,
    bool? freeBufferOnRelease,
    String? traceId,
    String? spanId,
    String? traceState,
    int? traceFlags,
    GetJwtFunc? getJwt,
    ClickHouseLogger? logger,
    Future<Socket> Function(String host, int port)? dial,
    DialStrategy? dialStrategy,
  }) {
    return ClickHouseOptions(
      host: host ?? this.host,
      port: port ?? this.port,
      addresses: addresses ?? this.addresses,
      connOpenStrategy: connOpenStrategy ?? this.connOpenStrategy,
      database: database ?? this.database,
      username: username ?? this.username,
      password: password ?? this.password,
      secure: secure ?? this.secure,
      skipVerify: skipVerify ?? this.skipVerify,
      tlsServerName: tlsServerName ?? this.tlsServerName,
      compress: compress ?? this.compress,
      compressionMethod: compressionMethod ?? this.compressionMethod,
      settings: settings ?? this.settings,
      connectTimeout: connectTimeout ?? this.connectTimeout,
      queryTimeout: queryTimeout ?? this.queryTimeout,
      readTimeout: readTimeout ?? this.readTimeout,
      dsnMaxOpenConns: dsnMaxOpenConns ?? this.dsnMaxOpenConns,
      dsnMaxIdleConns: dsnMaxIdleConns ?? this.dsnMaxIdleConns,
      dsnConnMaxLifetime: dsnConnMaxLifetime ?? this.dsnConnMaxLifetime,
      dsnMaxIdleConnLifetime:
          dsnMaxIdleConnLifetime ?? this.dsnMaxIdleConnLifetime,
      dsnBlockBufferSize: dsnBlockBufferSize ?? this.dsnBlockBufferSize,
      dsnMaxCompressionBuffer:
          dsnMaxCompressionBuffer ?? this.dsnMaxCompressionBuffer,
      compressLevel: compressLevel ?? this.compressLevel,
      initialUser: initialUser ?? this.initialUser,
      initialAddress: initialAddress ?? this.initialAddress,
      clientInfo: clientInfo ?? this.clientInfo,
      freeBufferOnRelease: freeBufferOnRelease ?? this.freeBufferOnRelease,
      traceId: traceId ?? this.traceId,
      spanId: spanId ?? this.spanId,
      traceState: traceState ?? this.traceState,
      traceFlags: traceFlags ?? this.traceFlags,
      getJwt: getJwt ?? this.getJwt,
      logger: logger ?? this.logger,
      dial: dial ?? this.dial,
      dialStrategy: dialStrategy ?? this.dialStrategy,
    );
  }

  // Parses a DSN in clickhouse[s]://[user[:pass]@]host[:port][/database][?key=val]
  //
  // Supported reserved query params:
  //   compress, compress_level, secure, skip_verify, tls_server_name,
  //   connect_timeout, dial_timeout, query_timeout, read_timeout,
  //   max_open_conns, max_idle_conns, conn_max_lifetime, max_idle_conn_lifetime,
  //   block_buffer_size, max_compression_buffer, connection_open_strategy,
  //   username, password, database, debug.
  // All other params are passed through as ClickHouse settings (parsed as
  // int / bool / string).
  factory ClickHouseOptions.fromDsn(String dsn) {
    final uri = Uri.parse(dsn);
    final scheme = uri.scheme;
    if (scheme != 'clickhouse' && scheme != 'clickhouses') {
      throw ArgumentError(
          'ClickHouseOptions.fromDsn: unsupported scheme "$scheme", expected "clickhouse" or "clickhouses"');
    }
    final isSecure = scheme == 'clickhouses';
    // Support comma-separated multi-host in the authority portion: handled via
    // the addresses param below; uri.host gives us only the first.
    final host = uri.host.isEmpty ? 'localhost' : uri.host;
    final port = uri.hasPort ? uri.port : (isSecure ? 9440 : 9000);
    final database =
        uri.pathSegments.isNotEmpty ? uri.pathSegments.first : 'default';
    final username = uri.userInfo.contains(':')
        ? uri.userInfo.split(':').first
        : uri.userInfo;
    final password = uri.userInfo.contains(':')
        ? uri.userInfo.substring(uri.userInfo.indexOf(':') + 1)
        : '';

    final q = uri.queryParameters;

    bool boolOf(String? v, {bool def = false}) {
      if (v == null || v.isEmpty) return def;
      final l = v.toLowerCase();
      return l == 'true' || l == '1' || l == 'yes' || l == 'on';
    }

    Duration? durOf(String? v) {
      if (v == null) return null;
      // Accept duration syntax "5s", "1m30s", "100ms" — or a plain number of seconds.
      final m = RegExp(r'^(\d+(?:\.\d+)?)(ms|us|ns|s|m|h)?$').firstMatch(v);
      if (m == null) {
        // Fall back to parsing as float seconds.
        final n = double.tryParse(v);
        if (n == null) return null;
        return Duration(milliseconds: (n * 1000).round());
      }
      final n = double.parse(m.group(1)!);
      switch (m.group(2)) {
        case 'ms':
          return Duration(milliseconds: n.round());
        case 'us':
          return Duration(microseconds: n.round());
        case 'ns':
          // Dart's Duration doesn't go sub-microsecond.
          return Duration(microseconds: (n / 1000).round());
        case 'm':
          return Duration(milliseconds: (n * 60 * 1000).round());
        case 'h':
          return Duration(milliseconds: (n * 3600 * 1000).round());
        case 's':
        case null:
        default:
          return Duration(milliseconds: (n * 1000).round());
      }
    }

    final compress = boolOf(q['compress']);
    final secure = isSecure || boolOf(q['secure']);
    final skipVerify = boolOf(q['skip_verify']);
    final tlsServerName = q['tls_server_name'];

    final connectTimeout = durOf(q['dial_timeout']) ?? durOf(q['connect_timeout']);
    final queryTimeout = durOf(q['query_timeout']);
    final readTimeout = durOf(q['read_timeout']);

    final maxOpenConns = q['max_open_conns'] != null
        ? int.tryParse(q['max_open_conns']!)
        : null;
    final maxIdleConns = q['max_idle_conns'] != null
        ? int.tryParse(q['max_idle_conns']!)
        : null;
    final connMaxLifetime = durOf(q['conn_max_lifetime']);
    final maxIdleConnLifetime = durOf(q['max_idle_conn_lifetime']);
    final blockBufferSize = q['block_buffer_size'] != null
        ? int.tryParse(q['block_buffer_size']!)
        : null;
    final maxCompressionBuffer = q['max_compression_buffer'] != null
        ? int.tryParse(q['max_compression_buffer']!)
        : null;
    final compressLevel = q['compress_level'] != null
        ? int.tryParse(q['compress_level']!)
        : null;

    CompressionMethod? compressionMethod;
    final cmRaw = q['compression_method'];
    if (cmRaw != null) {
      switch (cmRaw.toLowerCase()) {
        case 'none':
          compressionMethod = CompressionMethod.none;
        case 'lz4':
          compressionMethod = CompressionMethod.lz4;
        case 'lz4hc':
          compressionMethod = CompressionMethod.lz4hc;
        case 'zstd':
          compressionMethod = CompressionMethod.zstd;
        case 'gzip':
          compressionMethod = CompressionMethod.gzip;
        case 'deflate':
          compressionMethod = CompressionMethod.deflate;
        case 'br':
        case 'brotli':
          compressionMethod = CompressionMethod.brotli;
      }
    }

    ConnOpenStrategy strategy = ConnOpenStrategy.inOrder;
    switch (q['connection_open_strategy']) {
      case 'round_robin':
        strategy = ConnOpenStrategy.roundRobin;
      case 'random':
        strategy = ConnOpenStrategy.random;
      case 'in_order':
      default:
        strategy = ConnOpenStrategy.inOrder;
    }

    const reserved = <String>{
      'compress', 'compress_level', 'secure', 'skip_verify', 'tls_server_name',
      'connect_timeout', 'dial_timeout', 'query_timeout', 'read_timeout',
      'max_open_conns', 'max_idle_conns', 'conn_max_lifetime',
      'max_idle_conn_lifetime', 'block_buffer_size', 'max_compression_buffer',
      'connection_open_strategy', 'username', 'password', 'database', 'debug',
      'compression_method', 'client_info_product',
    };

    // Parse client_info_product=foo/1.0,bar/2.1 (a CSV of name/version pairs)
    // into a ClientInfo.
    ClientInfo? clientInfo;
    final cipRaw = q['client_info_product'];
    if (cipRaw != null && cipRaw.isNotEmpty) {
      final products = <({String name, String version})>[];
      for (final pair in cipRaw.split(',')) {
        final slash = pair.indexOf('/');
        if (slash <= 0) continue;
        products.add((
          name: pair.substring(0, slash).trim(),
          version: pair.substring(slash + 1).trim(),
        ));
      }
      if (products.isNotEmpty) clientInfo = ClientInfo(products: products);
    }

    // Classify unrecognized params: "true"/"false" → 1/0; numeric → int; else String.
    final settings = <String, Object?>{};
    for (final e in q.entries) {
      if (reserved.contains(e.key)) continue;
      final v = e.value;
      final l = v.toLowerCase();
      if (l == 'true') {
        settings[e.key] = 1;
      } else if (l == 'false') {
        settings[e.key] = 0;
      } else {
        final n = int.tryParse(v);
        settings[e.key] = n ?? v;
      }
    }

    final addresses = host.contains(',')
        ? host.split(',').map((h) => h.trim()).toList()
        : <String>[];

    final effUser = q['username'] ?? (username.isEmpty ? 'default' : username);
    final effPass = q['password'] ?? password;
    final effDb = q['database'] ?? (database.isEmpty ? 'default' : database);

    return ClickHouseOptions(
      host: addresses.isNotEmpty ? addresses.first.split(':').first : host,
      port: port,
      addresses: addresses,
      connOpenStrategy: strategy,
      database: effDb,
      username: effUser,
      password: effPass,
      secure: secure,
      skipVerify: skipVerify,
      tlsServerName: tlsServerName,
      compress: compress || compressionMethod != null,
      compressionMethod: compressionMethod,
      clientInfo: clientInfo,
      settings: settings,
      connectTimeout: connectTimeout,
      queryTimeout: queryTimeout,
      readTimeout: readTimeout,
      dsnMaxOpenConns: maxOpenConns,
      dsnMaxIdleConns: maxIdleConns,
      dsnConnMaxLifetime: connMaxLifetime,
      dsnMaxIdleConnLifetime: maxIdleConnLifetime,
      dsnBlockBufferSize: blockBufferSize,
      dsnMaxCompressionBuffer: maxCompressionBuffer,
      compressLevel: compressLevel,
    );
  }
}

// A single connection to a ClickHouse server over the native TCP protocol.
// Entry point: ClickHouseConnection.connect(opts).
class ClickHouseConnection {
  final Socket _socket;
  final ClickHouseBuffer _buffer;
  final ClickHouseReader _reader;
  late final ServerHandshake _server;
  int _revision; // negotiated min(client, server)
  bool _closed = false;
  final ClickHouseOptions _opts;

  // Serialises top-level operations so two concurrent callers in the same
  // isolate don't interleave packets on the socket. Dart's single-isolate
  // model makes this free as long as every entry point chains through [_run].
  Future<void> _opTail = Future.value();

  // The most recent streaming result handed to a caller. A connection can only
  // service one query at a time; if a new operation starts while a prior [Rows]
  // is still open, the background packet reader would race the new op over the
  // single socket. We detect that and throw a clear error instead of deadlocking.
  Rows? _activeRows;

  // Emit a structured log line if a logger was configured.
  void _log(String level, String message, [Map<String, Object?>? attrs]) {
    _opts.logger?.call(level, message, attrs);
  }

  void _guardIdle() {
    final rows = _activeRows;
    if (rows != null && !rows.isClosed) {
      throw StateError(
          'clickhouse: the previous query\'s Rows is still open. Call '
          'rows.close() (or fully drain it) before issuing another operation '
          'on this connection.');
    }
    _activeRows = null;
  }

  ClickHouseConnection._({
    required Socket socket,
    required ClickHouseBuffer buffer,
    required ClickHouseReader reader,
    required int revision,
    required ClickHouseOptions opts,
  })  : _socket = socket,
        _buffer = buffer,
        _reader = reader,
        _revision = revision,
        _opts = opts {
    // Watch the socket-closed signal so [isAlive] is an O(1) read instead of a
    // round-trip — a socket liveness probe using the Socket.done future.
    _socket.done.then((_) {
      _socketClosed = true;
    }).catchError((_) {
      _socketClosed = true;
    });
  }

  bool _socketClosed = false;

  // Cheap liveness check — returns false if the OS has reported the socket as
  // closed (FIN/RST received) or if [close] has been called. Use this in pool
  // health-check fast paths; fall back to [ping] when you need round-trip
  // confirmation.
  bool get isAlive => !_closed && !_socketClosed;

  ServerHandshake get serverInfo => _server;

  // Chains [fn] onto the operation queue so concurrent callers serialise
  // rather than interleave. The returned Future completes with [fn]'s result.
  // Used by [query], [exec], [asyncInsert], [prepareBatch], [ping].
  Future<T> _run<T>(Future<T> Function() fn) {
    final next = _opTail.then((_) => fn());
    // Swallow errors on the tail so a failed op doesn't poison subsequent ones.
    _opTail = next.then((_) {}, onError: (_) {});
    return next;
  }

  // Wall-clock time when the underlying TCP socket was established.
  // Used by pool to enforce `connMaxLifetime`.
  final DateTime connectedAt = DateTime.now();

  // Drops the buffered write buffer to release memory. Used by the pool when
  // `freeBufferOnRelease` is set.
  void freeBuffer() {
    _buffer.reset();
  }

  // Build a ServerContext reflecting the negotiated server handshake.
  // Threaded into Block.decode → columnFromType so column types can apply
  // server-version/timezone-dependent decoding (DateTime tz, Dynamic v3, JSON v3).
  ServerContext get serverContext => ServerContext(
        revision: _revision,
        versionMajor: _server.versionMajor,
        versionMinor: _server.versionMinor,
        versionPatch: _server.versionPatch,
        timezone: _server.timezone,
      );

  // Dials the server and performs the handshake.
  // If [opts.addresses] is non-empty, the configured `connOpenStrategy` cycles
  // through them on dial failure.
  static const String _jwtAuthMarker = 'jwt';

  // Monotonic per-isolate connection id handed to a DialStrategy (≈ Go connID).
  static int _connIdCounter = 0;

  static Future<ClickHouseConnection> connect(ClickHouseOptions opts) async {
    final attempts = _addressesToTry(opts);
    if (attempts.isEmpty) {
      throw const ErrAcquireConnNoAddress();
    }
    final connId = _connIdCounter++;
    Object? lastErr;
    for (final addr in attempts) {
      final colon = addr.lastIndexOf(':');
      final host = colon >= 0 ? addr.substring(0, colon) : addr;
      final port = colon >= 0
          ? int.tryParse(addr.substring(colon + 1)) ??
              (opts.secure ? 9440 : 9000)
          : (opts.secure ? 9440 : 9000);
      try {
        final Socket socket;
        if (opts.dialStrategy != null) {
          // Richer custom dialer: gets connection id + resolved address + opts,
          // and owns the transport (and any TLS). Wins over [dial].
          socket = await opts.dialStrategy!(DialContext(
            host: host,
            port: port,
            connId: connId,
            options: opts,
          ));
        } else if (opts.dial != null) {
          // Custom dialer owns the transport (and any TLS).
          socket = await opts.dial!(host, port);
        } else if (opts.secure) {
          // ignore: invalid_use_of_internal_member
          final ctx = SecurityContext.defaultContext;
          socket = await SecureSocket.connect(
            host,
            port,
            timeout: opts.connectTimeout,
            context: ctx,
            onBadCertificate: opts.skipVerify ? (_) => true : null,
          );
        } else {
          socket = await Socket.connect(host, port, timeout: opts.connectTimeout);
        }
        // tcpNoDelay may not apply to a custom/non-TCP socket; ignore failures.
        try {
          socket.setOption(SocketOption.tcpNoDelay, true);
        } catch (_) {}

        final buffer = ClickHouseBuffer();
        final reader = ClickHouseReader(socket, readTimeout: opts.readTimeout);

        // JWT auth: replace username/password before handshake.
        var effOpts = opts;
        if (opts.getJwt != null) {
          final jwt = await opts.getJwt!();
          effOpts = _withAuth(opts, _jwtAuthMarker, jwt);
        }

        final conn = ClickHouseConnection._(
          socket: socket,
          buffer: buffer,
          reader: reader,
          revision: dbmsTcpProtocolVersion,
          opts: effOpts,
        );

        await conn._handshake(effOpts);
        return conn;
      } catch (e) {
        lastErr = e;
      }
    }
    throw StateError(
        'ClickHouseConnection.connect: failed to connect to any of $attempts: $lastErr');
  }

  static List<String> _addressesToTry(ClickHouseOptions opts) {
    if (opts.addresses.isEmpty) {
      // No explicit address list: fall back to host:port, unless host is blank —
      // in which case there is nothing to dial (→ ErrAcquireConnNoAddress).
      if (opts.host.trim().isEmpty) return const [];
      return ['${opts.host}:${opts.port}'];
    }
    // Drop blank entries so a stray '' can't masquerade as a dial target.
    final addrs = opts.addresses.where((a) => a.trim().isNotEmpty).toList();
    if (addrs.isEmpty) return const [];
    switch (opts.connOpenStrategy) {
      case ConnOpenStrategy.inOrder:
        return addrs;
      case ConnOpenStrategy.roundRobin:
        return addrs; // simple rotation done across calls
      case ConnOpenStrategy.random:
        return addrs..shuffle();
    }
  }

  static ClickHouseOptions _withAuth(
          ClickHouseOptions src, String user, String pass) =>
      src.copyWith(username: user, password: pass);

  Future<void> _handshake(ClickHouseOptions opts) async {
    _buffer.writeByte(clientHello);
    encodeClientHandshake(_buffer);
    _buffer.writeString(opts.database);
    _buffer.writeString(opts.username);
    _buffer.writeString(opts.password);
    await _flush();

    final packet = await _reader.readByte();
    switch (packet) {
      case serverException:
        throw await decodeException(_reader);
      case serverHello:
        _server = await decodeServerHandshake(_reader);
      case serverEndOfStream:
        // handshake with EOS. Treat as a successful handshake with zero-value
        // server info and skip the revision downgrade/check below.
        _server = const ServerHandshake.empty();
        return;
      default:
        throw Exception('handshake: unexpected packet $packet');
    }

    if (_server.revision < dbmsMinRevisionWithClientInfo) {
      throw Exception(
          'clickhouse: unsupported server revision ${_server.revision} '
          '(minimum $dbmsMinRevisionWithClientInfo required)');
    }

    // Downgrade to the server revision if it is lower than the client's.
    if (_revision > _server.revision) {
      _revision = _server.revision;
    }

    // Send the addendum (quota key) for protocol revisions that expect it.
    if (_revision >= dbmsMinProtocolVersionWithAddendum) {
      await _sendAddendum();
    }
  }

  Future<void> _sendAddendum() async {
    if (_revision >= dbmsMinProtocolVersionWithQuotaKey) {
      _buffer.writeString(''); // quota_key — empty for now
    }
    await _flush();
  }

  Future<Rows> query(
    String sql, {
    String? queryId,
    String? quotaKey,
    Map<String, Object?>? settings,
    Map<String, String>? parameters,
    void Function(Progress)? onProgress,
    void Function(ProfileInfo)? onProfileInfo,
    void Function(List<ServerLog>)? onLog,
    void Function(List<ProfileEvent>)? onProfileEvents,
    Duration? timeout,
    List<ExternalTable>? externalTables,
    // Client-side bind args. If non-null, [sql] is rewritten via `bind(sql, args)`
    // before being sent.
    List<Object?>? args,
    // `send_profile_events = 0` for this query.
    bool disableProfileEvents = false,
    // of the connection-level ClientInfo, used for tagging queries with their
    // source product/version.
    ClientInfo? clientInfo,
    // backpressure buffer for incoming blocks. null = unbounded (default).
    int? blockBufferSize,
    // Per-query OpenTelemetry span. When any of these is set they override the
    // connection-level span for this query only. A valid span needs both a
    // 32-hex-char traceId and a 16-hex-char spanId.
    String? traceId,
    String? spanId,
    String? traceState,
    int? traceFlags,
    // Per-query timezone override for decoding DateTime/DateTime64 columns in
    // the result (IANA name, e.g. 'Asia/Kolkata'). Defaults to the server's
    // session timezone. Mirrors clickhouse-go's WithUserLocation.
    String? timezone,
    // External cancellation: complete this future to abort the in-flight query
    // (ClientCancel + close), surfacing a [QueryCancelledException]. The Dart
    // analogue of clickhouse-go's context cancellation. The connection is closed
    // and must not be reused afterwards.
    Future<void>? cancelTrigger,
  }) async {
    final effectiveSql = args == null ? sql : bind_lib.bind(sql, args);
    final ServerContext? querySc =
        timezone != null ? serverContext.withUserTimezone(timezone) : null;
    // Auto-append `max_execution_time` when a timeout is provided, so the
    // server also enforces the deadline.
    final effectiveTimeout = timeout ?? _opts.queryTimeout;
    final mergedSettings = <String, Object?>{...?settings};
    if (effectiveTimeout != null && effectiveTimeout.inSeconds > 1) {
      mergedSettings.putIfAbsent(
          'max_execution_time', () => effectiveTimeout.inSeconds + 5);
    }
    if (_canDisableProfileEvents(disableProfileEvents)) {
      mergedSettings['send_profile_events'] = 0;
    }
    Future<Rows> work() async {
      // A single deadline covers the WHOLE query lifecycle — the first-block
      // fetch AND the streaming of subsequent blocks. On breach we cancel the
      // query (ClientCancel + close) and surface a TimeoutException to the
      // caller, whether they are still awaiting the first block or draining the
      // stream.
      var timedOut = false;
      var cancelled = false;
      // Armed while this query owns the connection; disarmed when it settles so
      // a late trigger can't abort a *subsequent* query on a reused connection.
      var cancelArmed = true;
      Timer? deadline;
      TimeoutException timeoutErr() =>
          TimeoutException('ClickHouse query timed out after $effectiveTimeout');
      if (effectiveTimeout != null) {
        deadline = Timer(effectiveTimeout, () {
          timedOut = true;
          _cancel().catchError((_) {});
        });
      }
      cancelTrigger?.then((_) {
        if (!cancelArmed) return;
        cancelled = true;
        _cancel().catchError((_) {});
      }).catchError((_) {});
      final Block firstBlock;
      try {
        await _sendQuery(effectiveSql,
            queryId: queryId,
            quotaKey: quotaKey,
            settings: mergedSettings,
            parameters: parameters,
            externalTables: externalTables,
            clientInfo: clientInfo,
            traceId: traceId,
            spanId: spanId,
            traceState: traceState,
            traceFlags: traceFlags);
        firstBlock = await _firstBlock(sc: querySc);
      } catch (e) {
        deadline?.cancel();
        cancelArmed = false;
        if (cancelled) throw const QueryCancelledException();
        if (timedOut) throw timeoutErr();
        rethrow;
      }
      final streamController = StreamController<Block>();
      // Backpressure gate. When [blockBufferSize] is set, the producer waits
      // for the consumer to drain a block before adding the next, capping how
      // many un-consumed blocks the controller buffers (a bounded queue).
      int outstanding = 0;
      Completer<void>? drained;
      Block? totalsBlock;
      final bgFuture = _processPackets(
        onData: (block) async {
          if (block.rows == 0) return;
          if (blockBufferSize != null) {
            while (outstanding >= blockBufferSize) {
              drained ??= Completer<void>();
              await drained!.future;
            }
            outstanding++;
          }
          streamController.add(block);
        },
        onProgress: onProgress,
        onProfileInfo: onProfileInfo,
        onLog: onLog,
        onProfileEvents: onProfileEvents,
        onTotals: (block) {
          totalsBlock = block;
        },
        sc: querySc,
      ).then((_) {
        deadline?.cancel();
        cancelArmed = false;
        streamController.close();
      }).catchError((Object e) {
        deadline?.cancel();
        cancelArmed = false;
        // If the deadline fired or the caller cancelled, the socket close
        // surfaces here as a generic error — translate it to the specific
        // exception the caller asked about.
        streamController.addError(cancelled
            ? const QueryCancelledException()
            : timedOut
                ? timeoutErr()
                : e);
        streamController.close();
      });
      // Decrement the outstanding count when the consumer pulls a block,
      // releasing one slot in the producer gate.
      final stream = blockBufferSize == null
          ? streamController.stream
          : streamController.stream.map((b) {
              outstanding--;
              if (drained != null && !drained!.isCompleted) {
                drained!.complete();
                drained = null;
              }
              return b;
            });
      final rows = Rows(
        firstBlock: firstBlock,
        stream: stream,
        bgFuture: bgFuture,
        totalsBlockProvider: () => totalsBlock,
      );
      _activeRows = rows;
      return rows;
    }

    _guardIdle();
    // The deadline is handled inside work() (covers first-block + streaming).
    return _run(work);
  }

  // Executes a statement and discards all result rows.
  Future<void> exec(
    String sql, {
    String? queryId,
    String? quotaKey,
    Map<String, Object?>? settings,
    Map<String, String>? parameters,
    void Function(Progress)? onProgress,
    void Function(ProfileInfo)? onProfileInfo,
    void Function(List<ServerLog>)? onLog,
    void Function(List<ProfileEvent>)? onProfileEvents,
    Duration? timeout,
    List<ExternalTable>? externalTables,
    List<Object?>? args,
    bool disableProfileEvents = false,
    ClientInfo? clientInfo,
    // Per-query OpenTelemetry span (overrides the connection-level span).
    String? traceId,
    String? spanId,
    String? traceState,
    int? traceFlags,
    // External cancellation trigger — see query(). Completing it aborts the
    // in-flight exec (ClientCancel + close) and throws a QueryCancelledException.
    Future<void>? cancelTrigger,
  }) async {
    _guardIdle();
    final effectiveSql = args == null ? sql : bind_lib.bind(sql, args);
    final effectiveTimeout = timeout ?? _opts.queryTimeout;
    final mergedSettings = <String, Object?>{...?settings};
    if (effectiveTimeout != null && effectiveTimeout.inSeconds > 1) {
      mergedSettings.putIfAbsent(
          'max_execution_time', () => effectiveTimeout.inSeconds + 5);
    }
    if (_canDisableProfileEvents(disableProfileEvents)) {
      mergedSettings['send_profile_events'] = 0;
    }
    Future<void> work() async {
      await _sendQuery(effectiveSql,
          queryId: queryId,
          quotaKey: quotaKey,
          settings: mergedSettings,
          parameters: parameters,
          externalTables: externalTables,
          clientInfo: clientInfo,
          traceId: traceId,
          spanId: spanId,
          traceState: traceState,
          traceFlags: traceFlags);
      await _processPackets(
        onData: (_) {},
        onProgress: onProgress,
        onProfileInfo: onProfileInfo,
        onLog: onLog,
        onProfileEvents: onProfileEvents,
      );
    }

    return _run(() {
      var cancelled = false;
      var cancelArmed = true;
      cancelTrigger?.then((_) {
        if (!cancelArmed) return;
        cancelled = true;
        _cancel().catchError((_) {});
      }).catchError((_) {});

      Future<void> guarded() async {
        try {
          await work();
        } catch (e) {
          if (cancelled) throw const QueryCancelledException();
          rethrow;
        } finally {
          cancelArmed = false;
        }
      }

      if (effectiveTimeout != null) {
        return guarded().timeout(effectiveTimeout, onTimeout: () async {
          cancelArmed = false;
          await _cancel();
          throw TimeoutException(
              'ClickHouse exec timed out after $effectiveTimeout');
        });
      }
      return guarded();
    });
  }

  bool _canDisableProfileEvents(bool requested) =>
      requested && _server.version >= const ServerVersion(25, 11);

  // Returns the first row of a query as a Map, or null if no rows.
  Future<Map<String, Object?>?> queryRow(
    String sql, {
    String? queryId,
    String? quotaKey,
    Map<String, Object?>? settings,
    Map<String, String>? parameters,
    Duration? timeout,
    List<ExternalTable>? externalTables,
    List<Object?>? args,
    String? timezone,
  }) async {
    final rows = await query(sql,
        queryId: queryId,
        quotaKey: quotaKey,
        settings: settings,
        parameters: parameters,
        timeout: timeout,
        externalTables: externalTables,
        args: args,
        timezone: timezone);
    try {
      if (!await rows.next()) return null;
      return rows.toMap();
    } finally {
      await rows.close();
    }
  }

  // Drain all rows and convert each via [factory].
  Future<List<T>> selectAll<T>(
    String sql,
    T Function(Map<String, Object?> row) factory, {
    String? queryId,
    String? quotaKey,
    Map<String, Object?>? settings,
    Map<String, String>? parameters,
    Duration? timeout,
    List<ExternalTable>? externalTables,
    List<Object?>? args,
    String? timezone,
  }) async {
    final rows = await query(sql,
        queryId: queryId,
        quotaKey: quotaKey,
        settings: settings,
        parameters: parameters,
        timeout: timeout,
        externalTables: externalTables,
        args: args,
        timezone: timezone);
    final out = <T>[];
    try {
      while (await rows.next()) {
        out.add(factory(rows.toMap()));
      }
    } finally {
      await rows.close();
    }
    return out;
  }

  // Async INSERT — sends data via exec with async_insert settings.
  // [wait] = true blocks until ClickHouse flushes the buffer (wait_for_async_insert=1).
  Future<void> asyncInsert(
    String sql, {
    bool wait = false,
    Map<String, Object?>? settings,
    Map<String, String>? parameters,
    List<Object?>? args,
  }) async {
    await exec(sql,
        settings: {
          ...?settings,
          'async_insert': 1,
          'wait_for_async_insert': wait ? 1 : 0,
        },
        parameters: parameters,
        args: args);
  }

  // Sends ClientPing and expects ServerPong.
  Future<bool> ping() {
    _guardIdle();
    return _run(() async {
      if (_closed) return false;
      _buffer.writeByte(clientPing);
      await _flush();
      final packet = await _reader.readByte();
      return packet == serverPong;
    });
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _reader.cancel();
    await _socket.close();
  }

  // Sends ClientCancel and closes the connection).
  // Cancelled connections cannot be reused.
  Future<void> _cancel() async {
    try {
      _buffer.writeByte(clientCancel);
      await _flush();
    } catch (_) {}
    await close();
  }

  // Prepares an INSERT batch: sends the query, reads the column schema, and
  // returns a batch to buffer rows into.
  // [onRelease] is called when the batch is sent or aborted (used by pool).
  Future<ClickHouseBatch> prepareBatch(
    String sql, {
    String? queryId,
    String? quotaKey,
    void Function()? onRelease,
    Map<String, Object?>? settings,
    Map<String, String>? parameters,
    bool closeOnFlush = false,
  }) async {
    _guardIdle();
    final normalizedSql = _normalizeBatchSql(sql);
    await _sendQuery(normalizedSql,
        queryId: queryId,
        quotaKey: quotaKey,
        settings: settings,
        parameters: parameters);
    final schema = await _firstBlock();
    return createBatch(
      schema,
      () async {
        // Send data block, then empty terminator, then drain server response.
        if (schema.rows > 0) {
          await _sendData(schema, '');
        }
        await _sendData(Block(), '');
        await _processPackets(onData: (_) {});
      },
      onRelease ?? () {},
      flushFn: () async {
        // Flush emits the current data block; the INSERT remains open so
        // additional rows can be appended.
        if (schema.rows == 0) return;
        await _sendData(schema, '');
      },
      abortFn: () async {
        // Clean-terminate the open INSERT with an empty block (commits zero
        // rows) and drain the response, so the connection stays reusable.
        await _sendData(Block(), '');
        await _processPackets(onData: (_) {});
      },
      closeOnFlush: closeOnFlush,
    );
  }

  // Pool `WithReleaseConnection` support: opens the INSERT, reads the column
  // schema, then cleanly closes the INSERT (commits zero rows) so THIS
  // connection is immediately reusable/releasable. Returns the empty schema
  // block for the caller to buffer rows into.
  Future<Block> prepareBatchSchema(
    String sql, {
    String? queryId,
    String? quotaKey,
    Map<String, Object?>? settings,
    Map<String, String>? parameters,
  }) async {
    _guardIdle();
    final normalizedSql = _normalizeBatchSql(sql);
    await _sendQuery(normalizedSql,
        queryId: queryId,
        quotaKey: quotaKey,
        settings: settings,
        parameters: parameters);
    final schema = await _firstBlock();
    await _sendData(Block(), '');
    await _processPackets(onData: (_) {});
    return schema;
  }

  // Re-runs the INSERT on this connection and sends [block] as the data.
  // Used by a released batch's send() after re-acquiring a connection.
  Future<void> resendBatch(
    String sql,
    Block block, {
    String? queryId,
    String? quotaKey,
    Map<String, Object?>? settings,
    Map<String, String>? parameters,
  }) async {
    _guardIdle();
    final normalizedSql = _normalizeBatchSql(sql);
    await _sendQuery(normalizedSql,
        queryId: queryId,
        quotaKey: quotaKey,
        settings: settings,
        parameters: parameters);
    await _firstBlock(); // discard the re-sent schema
    if (block.rows > 0) {
      await _sendData(block, '');
    }
    await _sendData(Block(), '');
    await _processPackets(onData: (_) {});
  }

  static final _insertRe = RegExp(
    r'(INSERT\s+INTO\s+[^\s(,;]+(?:\s*\([^)]*\))?)',
    caseSensitive: false,
  );

  // Trim trailing ` FORMAT X` or ` VALUES (...)`/` VALUES` so users can pass a
  // full-SQL string and we still extract just the `INSERT INTO tbl (...)` head.
  static final _formatSuffixRe = RegExp(
    r'\s+FORMAT\s+[A-Za-z0-9_]+\s*;?\s*$',
    caseSensitive: false,
  );
  static final _valuesSuffixRe = RegExp(
    r'\s+VALUES\s*(?:\(.*\))?\s*;?\s*$',
    caseSensitive: false,
    dotAll: true,
  );

  static String _normalizeBatchSql(String sql) {
    var trimmed = sql.trim();
    trimmed = trimmed.replaceFirst(_formatSuffixRe, '');
    trimmed = trimmed.replaceFirst(_valuesSuffixRe, '');
    final match = _insertRe.firstMatch(trimmed);
    if (match == null) throw ArgumentError('Not a valid INSERT query: $sql');
    return '${match.group(1)!} FORMAT Native';
  }

  // Encodes and sends a ClientQuery packet.
  Future<void> _sendQuery(
    String body, {
    String? queryId,
    String? quotaKey,
    Map<String, Object?>? settings,
    Map<String, String>? parameters,
    List<ExternalTable>? externalTables,
    ClientInfo? clientInfo,
    // Per-query OpenTelemetry span overrides; fall back to the connection-level
    // span from _opts when not provided for this query.
    String? traceId,
    String? spanId,
    String? traceState,
    int? traceFlags,
  }) async {
    _log('debug', 'send query', {
      if (queryId != null && queryId.isNotEmpty) 'query_id': queryId,
      'sql': body,
    });
    _buffer.writeByte(clientQuery);
    // Real local socket address, sent as the initial_address field.
    final localAddr = _opts.initialAddress ??
        '${_socket.address.address}:${_socket.port}';
    // Compose the ClientInfo string. Per-query [clientInfo] wins over the
    // connection-level one. Language + OS metadata (`lv:` / `os:`) is always
    // appended to the parenthesised comment, matching clickhouse-go's
    // ClientInfo.String() — so system.query_log records the client's runtime.
    final effectiveCi = clientInfo ?? _opts.clientInfo;
    final parts = <String>[
      for (final p in effectiveCi?.products ?? const <({String name, String version})>[])
        '${p.name}/${p.version}',
      '$clientName/$clientVersionMajor.$clientVersionMinor.$clientVersionPatch',
    ];
    final commentChunks = <String>[
      ...?effectiveCi?.comments,
      'lv:dart/${Platform.version.split(' ').first}',
      'os:${Platform.operatingSystem}',
    ];
    final clientNameOverride =
        '${parts.join(' ')} (${commentChunks.join('; ')})';
    encodeQuery(
      buf: _buffer,
      queryId: queryId ?? '',
      quotaKey: quotaKey ?? '',
      initialUser: _opts.initialUser,
      initialAddress: localAddr,
      clientNameOverride: clientNameOverride,
      traceId: traceId ?? _opts.traceId,
      spanId: spanId ?? _opts.spanId,
      traceState: traceState ?? _opts.traceState,
      traceFlags: traceFlags ?? _opts.traceFlags,
      body: body,
      revision: _revision,
      compress: _opts.compress,
      settings: {..._opts.settings, ...?settings},
      parameters: parameters ?? const {},
    );
    // Send external tables as named data blocks before the empty terminator.
    for (final table in externalTables ?? const <ExternalTable>[]) {
      await _sendData(table.block, table.name);
    }
    await _sendData(Block(), '');
    await _flush();
  }

  // Effective compression method: honours explicit [compressionMethod] when
  // set, otherwise falls back to LZ4 when [compress]=true, else none.
  CompressionMethod get _effectiveCompressionMethod {
    if (!_opts.compress) return CompressionMethod.none;
    return _opts.compressionMethod ?? CompressionMethod.lz4;
  }

  // Default cap on how many bytes are compressed into a single frame before the
  // frame is flushed to the socket — matches clickhouse-go's 10 MiB default.
  static const int _defaultMaxCompressionBuffer = 10 * 1024 * 1024;

  Future<void> _sendData(Block block, String name) async {
    _buffer.writeByte(clientData);
    _buffer.writeString(name);
    final method = _effectiveCompressionMethod;
    if (method != CompressionMethod.none) {
      // Encode block into a temporary buffer, then compress.
      final tmp = ClickHouseBuffer();
      block.encode(tmp, _revision);
      final uncompressed = tmp.bytes;
      final maxBuf =
          _opts.dsnMaxCompressionBuffer ?? _defaultMaxCompressionBuffer;
      if (uncompressed.length > maxBuf) {
        // Large block: split the encoded bytes into <= maxBuf chunks, each sent
        // as its own compressed frame and flushed to the socket immediately, so
        // the write buffer never holds the whole compressed block at once. The
        // server reassembles the frames into the byte stream and decodes the
        // block (multiple frames per ClientData packet is valid — this mirrors
        // clickhouse-go's per-column `compressionBuffer` flush).
        var offset = 0;
        while (offset < uncompressed.length) {
          final end = offset + maxBuf < uncompressed.length
              ? offset + maxBuf
              : uncompressed.length;
          final chunk = Uint8List.sublistView(uncompressed, offset, end);
          final frameBytes = <int>[];
          writeCompressedFrame(method, chunk, frameBytes,
              level: _opts.compressLevel);
          _buffer.writeRaw(frameBytes);
          // First iteration flushes the ClientData header + first frame;
          // subsequent iterations flush continuation frames of the same packet.
          await _flush();
          offset = end;
        }
        return;
      }
      final frameBytes = <int>[];
      writeCompressedFrame(method, uncompressed, frameBytes,
          level: _opts.compressLevel);
      _buffer.writeRaw(frameBytes);
    } else {
      block.encode(_buffer, _revision);
    }
    await _flush();
  }

  // compressible=true only for serverData/Totals/Extremes; Log and ProfileEvents are raw.
  // [sc] overrides the decode ServerContext (per-query timezone); null = default.
  Future<Block> _readData({bool compressible = true, ServerContext? sc}) async {
    await _reader.readString(); // block name — ignored
    if (_opts.compress && compressible) {
      return _readCompressedBlock(sc: sc);
    }
    return Block.decode(_reader, _revision, sc: sc ?? serverContext);
  }

  // Read one compressed frame from the TCP stream and decode the Block.
  // Method byte in the frame header selects the codec; ZSTD/Brotli require
  // codecs registered via [registerCodec].
  Future<Block> _readCompressedBlock({ServerContext? sc}) async {
    // Read the 25-byte frame header to get sizes
    final header = await _reader.readBytes(25);
    final headerBd = ByteData.sublistView(header);
    final compressedSize = headerBd.getUint32(17, Endian.little); // includes 9-byte sub-header
    final compressedDataSize = compressedSize - 9;

    // Read the compressed data
    final compressedData = await _reader.readBytes(compressedDataSize);

    // Reassemble the full frame: header + compressedData
    final frame = Uint8List(25 + compressedDataSize);
    frame.setRange(0, 25, header);
    frame.setRange(25, 25 + compressedDataSize, compressedData);

    final (decompressed, _) = readCompressedFrame(frame, 0);
    final tmpReader = ClickHouseReader.fromBytes(decompressed);
    return Block.decode(tmpReader, _revision, sc: sc ?? serverContext);
  }

  // Reads packets until ServerData (schema/first block) or ServerEndOfStream.
  // [sc] overrides the decode ServerContext (per-query timezone).
  Future<Block> _firstBlock({ServerContext? sc}) async {
    while (true) {
      final packet = await _reader.readByte();
      switch (packet) {
        case serverData:
          return _readData(sc: sc);
        case serverEndOfStream:
          return Block(); // DDL or empty result
        default:
          await _handlePacket(packet, onData: null, sc: sc);
      }
    }
  }

  Future<void> _processPackets({
    required FutureOr<void> Function(Block) onData,
    void Function(Progress)? onProgress,
    void Function(ProfileInfo)? onProfileInfo,
    void Function(List<ServerLog>)? onLog,
    void Function(List<ProfileEvent>)? onProfileEvents,
    void Function(Block)? onTotals,
    ServerContext? sc,
  }) async {
    while (true) {
      final packet = await _reader.readByte();
      if (packet == serverEndOfStream) return;
      await _handlePacket(
        packet,
        onData: onData,
        onProgress: onProgress,
        onProfileInfo: onProfileInfo,
        onLog: onLog,
        onProfileEvents: onProfileEvents,
        onTotals: onTotals,
        sc: sc,
      );
    }
  }

  Future<void> _handlePacket(
    int packet, {
    required FutureOr<void> Function(Block)? onData,
    void Function(Progress)? onProgress,
    void Function(ProfileInfo)? onProfileInfo,
    void Function(List<ServerLog>)? onLog,
    void Function(List<ProfileEvent>)? onProfileEvents,
    void Function(Block)? onTotals,
    ServerContext? sc,
  }) async {
    switch (packet) {
      case serverData:
        final block = await _readData(sc: sc);
        if (onData != null && block.rows > 0) {
          await onData(block);
        }
      case serverTotals:
        final block = await _readData(sc: sc);
        if (onTotals != null && block.rows > 0) {
          onTotals(block);
        } else if (onData != null && block.rows > 0) {
          await onData(block);
        }
      case serverExtremes:
        final block = await _readData(sc: sc);
        if (onData != null && block.rows > 0) {
          await onData(block);
        }
      case serverException:
        throw await decodeException(_reader);
      case serverProgress:
        final progress = await decodeProgress(_reader, _revision);
        onProgress?.call(progress);
      case serverProfileInfo:
        final pi = await decodeProfileInfo(_reader);
        onProfileInfo?.call(pi);
      case serverLog:
        final block = await _readData(compressible: false);
        if (onLog != null) {
          onLog(decodeLogBlock(block));
        }
      case serverTableColumns:
        // Decode the {first, second} TableColumns pair and discard it (the
        // server sends it for some queries; it carries no result data).
        await decodeTableColumns(_reader);
      case serverProfileEvents:
        final block = await _readData(compressible: false);
        if (onProfileEvents != null) {
          onProfileEvents(decodeProfileEventsBlock(block));
        }
      default:
        throw Exception('clickhouse: unexpected server packet $packet');
    }
  }

  Future<void> _flush() async {
    final data = _buffer.bytes;
    if (data.isEmpty) return;
    _buffer.reset();
    _socket.add(data);
    await _socket.flush();
  }
}
