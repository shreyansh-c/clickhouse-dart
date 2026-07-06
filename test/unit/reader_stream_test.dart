// Streaming reader paths that a static byte buffer can't reach: read timeout,
// socket close, stream error, and cancel.
import 'dart:async';

import 'package:clickhouse_dart/src/protocol/buffer.dart';
import 'package:clickhouse_dart/src/protocol/reader.dart';
import 'package:test/test.dart';

void main() {
  test('readTimeout fires when data stalls', () async {
    final ctrl = StreamController<List<int>>();
    final r = ClickHouseReader(ctrl.stream,
        readTimeout: const Duration(milliseconds: 50));
    await expectLater(r.readByte(), throwsA(isA<ReadTimeoutException>()));
    await ctrl.close();
  });

  test('a closed stream surfaces SocketClosedException', () async {
    final ctrl = StreamController<List<int>>();
    final r = ClickHouseReader(ctrl.stream);
    final f = r.readByte();
    await ctrl.close();
    await expectLater(f, throwsA(isA<SocketClosedException>()));
  });

  test('a stream error surfaces to a pending read', () async {
    final ctrl = StreamController<List<int>>();
    final r = ClickHouseReader(ctrl.stream);
    final f = r.readByte();
    ctrl.addError(Exception('socket boom'));
    await expectLater(f, throwsA(isA<Exception>()));
    await ctrl.close();
  });

  test('cancel fails an in-flight read', () async {
    final ctrl = StreamController<List<int>>();
    final r = ClickHouseReader(ctrl.stream);
    // Attach the expectation before cancel() so the read error isn't observed
    // as unhandled during cancel's async gap.
    final expectation =
        expectLater(r.readByte(), throwsA(isA<SocketClosedException>()));
    await r.cancel();
    await expectation;
    await ctrl.close();
  });

  test('reads primitives across chunk boundaries', () async {
    final buf = ClickHouseBuffer()
      ..writeUVarInt(300)
      ..writeString('hi')
      ..writeInt64(-5);
    final bytes = buf.bytes;
    // Feed the bytes one at a time to exercise the multi-chunk buffering.
    final ctrl = StreamController<List<int>>();
    final r = ClickHouseReader(ctrl.stream);
    for (final b in bytes) {
      ctrl.add([b]);
    }
    expect(await r.readUVarInt(), equals(300));
    expect(await r.readString(), equals('hi'));
    expect(await r.readInt64(), equals(-5));
    await ctrl.close();
  });
}
