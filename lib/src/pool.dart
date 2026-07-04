// ClickHousePool — manages a set of ClickHouseConnection instances.
//
// Lifecycle:
//   - acquire (`_acquire`) — pull an idle connection (skipping expired or dead
//     ones) or open a new one up to maxOpen. Blocks on a wait queue if pool is
//     at capacity.
//   - release (`_release`) — return to pool unless connection is errored or
//     past its lifetime, in which case close it.
//   - eviction timer — periodically closes idle connections past their lifetime
//     or idle timeout.

import 'dart:async';
import 'package:meta/meta.dart';

import 'batch.dart';
import 'connection.dart';
import 'errors.dart';
import 'external_table.dart';
import 'protocol/block.dart';
import 'protocol/handshake.dart';
import 'protocol/progress.dart';
import 'rows.dart';

class _IdleConn {
  final ClickHouseConnection conn;
  final int id;
  final DateTime _createdAt = DateTime.now();
  DateTime _idleSince = DateTime.now();

  _IdleConn(this.conn, this.id);

  bool isExpired(Duration maxLifetime) =>
      DateTime.now().difference(_createdAt) >= maxLifetime;

  bool isIdleTooLong(Duration idleTimeout) =>
      DateTime.now().difference(_idleSince) >= idleTimeout;

  Duration get age => DateTime.now().difference(_createdAt);

  void markIdle() => _idleSince = DateTime.now();
}

@immutable
class PoolStats {
  final int open;
  final int idle;
  final int maxOpen;
  final int maxIdle;
  final int waiters;

  const PoolStats({
    required this.open,
    required this.idle,
    required this.maxOpen,
    required this.maxIdle,
    required this.waiters,
  });
  @override
  bool operator ==(Object other) =>
      other is PoolStats &&
      open == other.open &&
      idle == other.idle &&
      maxOpen == other.maxOpen &&
      maxIdle == other.maxIdle &&
      waiters == other.waiters;

  @override
  int get hashCode => Object.hash(open, idle, maxOpen, maxIdle, waiters);


  @override
  String toString() =>
      'PoolStats(open=$open, idle=$idle, maxOpen=$maxOpen, maxIdle=$maxIdle, waiters=$waiters)';
}

class ClickHousePool {
  final ClickHouseOptions _opts;
  final int _maxOpen;
  final int _maxIdle;
  final Duration _maxLifetime;
  final Duration? _idleTimeout;
  final Duration? _waitTimeout;
  final Duration _healthCheckInterval;
  final bool _freeBufferOnRelease;

  final _idle = <_IdleConn>[];
  int _open = 0;
  int _connSeq = 0;
  final _waiters = <Completer<ClickHouseConnection>>[];
  bool _closed = false;
  Timer? _evictTimer;

  ClickHousePool({
    required ClickHouseOptions options,
    int maxOpen = 10,
    int? maxIdle,
    Duration maxLifetime = const Duration(hours: 1),
    Duration? idleTimeout = const Duration(minutes: 10),
    Duration? waitTimeout,
    // Default to a 30s health check: connections idle longer than this are
    // pinged before being handed out.
    Duration healthCheckInterval = const Duration(seconds: 30),
    bool freeBufferOnRelease = false,
  })  : _opts = options,
        _maxOpen = maxOpen,
        _maxIdle = maxIdle ?? maxOpen,
        _maxLifetime = maxLifetime,
        _idleTimeout = idleTimeout,
        _waitTimeout = waitTimeout ?? options.connectTimeout,
        _healthCheckInterval = healthCheckInterval,
        _freeBufferOnRelease = freeBufferOnRelease {
    // Eviction ticker matches the connection lifetime, clamped to [30s, 1h] to
    // keep CPU overhead reasonable.
    final tickEvery =
        _maxLifetime < const Duration(seconds: 30) ? const Duration(seconds: 30)
            : (_maxLifetime > const Duration(hours: 1) ? const Duration(hours: 1)
                : _maxLifetime);
    _evictTimer = Timer.periodic(tickEvery, (_) => _evictExpired());
  }

  Future<ClickHouseConnection> _acquire() async {
    if (_closed) throw StateError('ClickHousePool is closed');

    // Pull a non-expired, non-idle-timed-out idle connection.
    while (_idle.isNotEmpty) {
      final entry = _idle.removeLast();
      if (!entry.isExpired(_maxLifetime) &&
          (_idleTimeout == null || !entry.isIdleTooLong(_idleTimeout))) {
        // Health check: ping if connection has been idle longer than the interval.
        if (entry.isIdleTooLong(_healthCheckInterval)) {
          final ok = await entry.conn.ping().catchError((_) => false);
          if (!ok) {
            _open--;
            entry.conn.close().catchError((_) {});
            continue;
          }
        }
        return entry.conn;
      }
      _open--;
      entry.conn.close().catchError((_) {});
    }

    // Open a new connection if under the limit.
    if (_open < _maxOpen) {
      _open++;
      try {
        return await ClickHouseConnection.connect(_opts);
      } catch (e) {
        _open--;
        _notifyWaiters();
        rethrow;
      }
    }

    // Block until a connection is returned to the pool.
    final completer = Completer<ClickHouseConnection>();
    _waiters.add(completer);
    if (_waitTimeout != null) {
      return completer.future.timeout(
        _waitTimeout,
        onTimeout: () {
          _waiters.remove(completer);
          throw const ErrAcquireConnTimeout();
        },
      );
    }
    return completer.future;
  }

  void _release(ClickHouseConnection conn, {bool isError = false}) {
    if (isError) {
      _open--;
      conn.close().catchError((_) {});
      _notifyWaiters();
      return;
    }
    // Release-side lifetime check. The eviction timer runs only at intervals,
    // so without this an expired connection could be pooled and handed back out
    // briefly before the next tick.
    final created = conn.connectedAt;
    if (DateTime.now().difference(created) >= _maxLifetime) {
      _open--;
      conn.close().catchError((_) {});
      _notifyWaiters();
      return;
    }
    if (_freeBufferOnRelease) {
      conn.freeBuffer();
    }
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete(conn);
      return;
    }
    // Discard connection if we are over the maxIdle limit.
    if (_idle.length >= _maxIdle) {
      _open--;
      conn.close().catchError((_) {});
      return;
    }
    _connSeq++;
    final entry = _IdleConn(conn, _connSeq)..markIdle();
    _idle.add(entry);
  }

  void _notifyWaiters() {
    if (_waiters.isEmpty || _open >= _maxOpen) return;
    final waiter = _waiters.removeAt(0);
    _open++;
    ClickHouseConnection.connect(_opts).then((conn) {
      waiter.complete(conn);
    }).catchError((Object e) {
      _open--;
      waiter.completeError(e);
      _notifyWaiters();
    });
  }

  void _evictExpired() {
    _idle.removeWhere((entry) {
      if (entry.isExpired(_maxLifetime) ||
          (_idleTimeout != null && entry.isIdleTooLong(_idleTimeout))) {
        _open--;
        entry.conn.close().catchError((_) {});
        return true;
      }
      return false;
    });
  }

  // Returns a snapshot of connection pool statistics.
  PoolStats get stats => PoolStats(
        open: _open,
        idle: _idle.length,
        maxOpen: _maxOpen,
        maxIdle: _maxIdle,
        waiters: _waiters.length,
      );

  // Server version — acquires a connection, reads its server handshake info, releases.
  Future<ServerHandshake> serverVersion() async {
    final conn = await _acquire();
    try {
      return conn.serverInfo;
    } finally {
      _release(conn);
    }
  }

  Future<T> _withConn<T>(Future<T> Function(ClickHouseConnection) fn) async {
    final conn = await _acquire();
    bool bad = false;
    try {
      return await fn(conn);
    } catch (_) {
      bad = true;
      rethrow;
    } finally {
      _release(conn, isError: bad);
    }
  }

  Future<Rows> query(
    String sql, {
    String? queryId,
    String? quotaKey,
    Map<String, Object?>? settings,
    Map<String, String>? parameters,
    void Function(Progress)? onProgress,
    Duration? timeout,
    List<ExternalTable>? externalTables,
    List<Object?>? args,
  }) async {
    final conn = await _acquire();
    try {
      final rows = await conn.query(sql,
          queryId: queryId,
          quotaKey: quotaKey,
          settings: settings,
          parameters: parameters,
          onProgress: onProgress,
          timeout: timeout,
          externalTables: externalTables,
          args: args);
      rows.setOnClose(() => _release(conn));
      return rows;
    } catch (e) {
      _release(conn, isError: true);
      rethrow;
    }
  }

  Future<void> exec(
    String sql, {
    String? queryId,
    String? quotaKey,
    Map<String, Object?>? settings,
    Map<String, String>? parameters,
    void Function(Progress)? onProgress,
    Duration? timeout,
    List<ExternalTable>? externalTables,
    List<Object?>? args,
  }) =>
      _withConn((c) => c.exec(sql,
          queryId: queryId,
          quotaKey: quotaKey,
          settings: settings,
          parameters: parameters,
          onProgress: onProgress,
          timeout: timeout,
          externalTables: externalTables,
          args: args));

  Future<void> asyncInsert(
    String sql, {
    bool wait = false,
    Map<String, Object?>? settings,
    Map<String, String>? parameters,
  }) =>
      _withConn((c) => c.asyncInsert(sql,
          wait: wait, settings: settings, parameters: parameters));

  Future<bool> ping() => _withConn((c) => c.ping());

  // Prepares an INSERT batch.
  //
  // With [releaseConnection], the connection is returned to the pool
  // immediately after the column schema is fetched, and a fresh one is
  // re-acquired only for the duration of `send()`. This lets many batches be
  // prepared/filled without each holding a pool slot. [closeOnFlush] finalizes
  // and releases on `flush()`.
  Future<ClickHouseBatch> prepareBatch(
    String sql, {
    String? queryId,
    String? quotaKey,
    Map<String, Object?>? settings,
    Map<String, String>? parameters,
    bool releaseConnection = false,
    bool closeOnFlush = false,
  }) async {
    if (!releaseConnection) {
      final conn = await _acquire();
      try {
        return await conn.prepareBatch(
          sql,
          queryId: queryId,
          quotaKey: quotaKey,
          settings: settings,
          parameters: parameters,
          onRelease: () => _release(conn),
          closeOnFlush: closeOnFlush,
        );
      } catch (e) {
        _release(conn, isError: true);
        rethrow;
      }
    }

    // WithReleaseConnection: fetch the schema, then release the connection
    // straight away; send() re-acquires a fresh one.
    final conn = await _acquire();
    final Block schema;
    try {
      schema = await conn.prepareBatchSchema(
        sql,
        queryId: queryId,
        quotaKey: quotaKey,
        settings: settings,
        parameters: parameters,
      );
    } catch (e) {
      _release(conn, isError: true);
      rethrow;
    }
    _release(conn);

    return createBatch(
      schema,
      () async {
        final c2 = await _acquire();
        try {
          await c2.resendBatch(
            sql,
            schema,
            queryId: queryId,
            quotaKey: quotaKey,
            settings: settings,
            parameters: parameters,
          );
        } catch (e) {
          _release(c2, isError: true);
          rethrow;
        }
        _release(c2);
      },
      () {}, // connection was already released at prepare time
      closeOnFlush: closeOnFlush,
    );
  }

  Future<void> close() async {
    _closed = true;
    _evictTimer?.cancel();
    for (final entry in _idle) {
      await entry.conn.close().catchError((_) {});
    }
    _idle.clear();
    for (final w in _waiters) {
      w.completeError(StateError('ClickHousePool is closed'));
    }
    _waiters.clear();
  }
}
