// Buffered binary reader over a TCP socket stream.

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import '../errors.dart';

class ClickHouseReader {
  final _chunks = Queue<Uint8List>();
  int _chunkOffset = 0;
  int _totalAvailable = 0;
  Completer<void>? _waiter;
  bool _done = false;
  Object? _error;
  late final StreamSubscription<List<int>> _sub;

  // Optional safety net: if a socket read blocks longer than this, fail with
  // [ReadTimeoutException] instead of hanging forever. null = wait indefinitely.
  final Duration? _readTimeout;

  // Create a reader backed by a static byte buffer (e.g., decompressed LZ4 data).
  ClickHouseReader.fromBytes(Uint8List bytes) : _readTimeout = null {
    _chunks.addLast(bytes);
    _totalAvailable = bytes.length;
    _done = true; // no more data will arrive
    _sub = const Stream<List<int>>.empty().listen((_) {});
  }

  ClickHouseReader(Stream<List<int>> stream, {Duration? readTimeout})
      : _readTimeout = readTimeout {
    _sub = stream.listen(
      (data) {
        _chunks.addLast(Uint8List.fromList(data));
        _totalAvailable += data.length;
        _waiter?.complete();
        _waiter = null;
      },
      onDone: () {
        _done = true;
        _waiter?.completeError(const SocketClosedException());
        _waiter = null;
      },
      onError: (Object e) {
        _error = e;
        _waiter?.completeError(e);
        _waiter = null;
      },
      cancelOnError: false,
    );
  }

  Future<void> cancel() async {
    // Fail any in-flight read so a concurrent packet reader doesn't await a
    // completer that will never fire (e.g. when the connection is closed to
    // cancel a query). Without this, cancelling mid-read deadlocks the reader.
    _done = true;
    _waiter?.completeError(const SocketClosedException());
    _waiter = null;
    await _sub.cancel();
  }

  Future<void> _ensureAvailable(int n) async {
    while (_totalAvailable < n) {
      if (_error != null) throw _error!;
      if (_done) throw const SocketClosedException();
      _waiter = Completer<void>();
      final wait = _waiter!.future;
      final rt = _readTimeout;
      if (rt != null) {
        await wait.timeout(rt, onTimeout: () {
          _waiter = null;
          throw ReadTimeoutException(rt);
        });
      } else {
        await wait;
      }
    }
  }

  // ReadByte — read a single byte
  Future<int> readByte() async {
    await _ensureAvailable(1);
    final chunk = _chunks.first;
    final b = chunk[_chunkOffset++];
    _totalAvailable--;
    if (_chunkOffset >= chunk.length) {
      _chunks.removeFirst();
      _chunkOffset = 0;
    }
    return b;
  }

  // ReadBytes — read exactly n bytes
  Future<Uint8List> readBytes(int n) async {
    if (n == 0) return Uint8List(0);
    await _ensureAvailable(n);
    final result = Uint8List(n);
    int written = 0;
    while (written < n) {
      final chunk = _chunks.first;
      final available = chunk.length - _chunkOffset;
      final toRead = available < (n - written) ? available : (n - written);
      result.setRange(written, written + toRead, chunk, _chunkOffset);
      written += toRead;
      _chunkOffset += toRead;
      _totalAvailable -= toRead;
      if (_chunkOffset >= chunk.length) {
        _chunks.removeFirst();
        _chunkOffset = 0;
      }
    }
    return result;
  }

  // readUVarInt — unsigned LEB128 varint.
  Future<int> readUVarInt() async {
    int result = 0;
    int shift = 0;
    while (true) {
      final b = await readByte();
      result |= (b & 0x7F) << shift;
      if (b & 0x80 == 0) break;
      shift += 7;
    }
    return result;
  }

  // Str — UVarInt(len) + UTF-8 bytes
  Future<String> readString() async {
    final len = await readUVarInt();
    if (len == 0) return '';
    final bytes = await readBytes(len);
    return utf8.decode(bytes);
  }

  // Bool — 1 byte
  Future<bool> readBool() async => (await readByte()) != 0;

  // Int32 — 4 bytes little-endian signed
  Future<int> readInt32() async {
    final b = await readBytes(4);
    return ByteData.sublistView(b).getInt32(0, Endian.little);
  }

  // UInt32 — 4 bytes little-endian unsigned
  Future<int> readUInt32() async {
    final b = await readBytes(4);
    return ByteData.sublistView(b).getUint32(0, Endian.little);
  }

  // Int64 — 8 bytes little-endian signed
  Future<int> readInt64() async {
    final b = await readBytes(8);
    return ByteData.sublistView(b).getInt64(0, Endian.little);
  }

  // UInt64 — 8 bytes little-endian unsigned (returned as int; negative = >2^63)
  Future<int> readUInt64() async {
    final b = await readBytes(8);
    return ByteData.sublistView(b).getUint64(0, Endian.little);
  }

  // Float32 — 4 bytes little-endian IEEE-754
  Future<double> readFloat32() async {
    final b = await readBytes(4);
    return ByteData.sublistView(b).getFloat32(0, Endian.little);
  }

  // Float64 — 8 bytes little-endian IEEE-754
  Future<double> readFloat64() async {
    final b = await readBytes(8);
    return ByteData.sublistView(b).getFloat64(0, Endian.little);
  }
}

class SocketClosedException implements ClickHouseError {
  const SocketClosedException();
  @override
  String toString() => 'clickhouse: connection closed unexpectedly';
}

// Thrown when a socket read blocks longer than the configured read timeout.
class ReadTimeoutException implements ClickHouseError {
  final Duration timeout;
  const ReadTimeoutException(this.timeout);
  @override
  String toString() =>
      'clickhouse: read timed out after $timeout (no data from server)';
}
