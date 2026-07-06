// Shared helper for column-level unit tests (not a test file itself).
//
// Encodes values through a column (including its state prefix) and decodes a
// fresh column back — the unit-level analogue of a server round-trip, without
// needing a live ClickHouse.
import 'package:clickhouse_dart/src/column/column.dart';
import 'package:clickhouse_dart/src/column/registry.dart';
import 'package:clickhouse_dart/src/protocol/buffer.dart';
import 'package:clickhouse_dart/src/protocol/reader.dart';
import 'package:clickhouse_dart/src/protocol/server_context.dart';

Future<Column> roundTripColumn(
  String type,
  List<Object?> values, {
  ServerContext sc = defaultServerContext,
}) async {
  final enc = columnFromType(type, 'c', sc);
  for (final v in values) {
    enc.addValue(v);
  }
  final buf = ClickHouseBuffer();
  enc.writeStatePrefix(buf);
  enc.encode(buf);

  final reader = ClickHouseReader.fromBytes(buf.bytes);
  final dec = columnFromType(type, 'c', sc);
  await dec.readStatePrefix(reader);
  await dec.decode(reader, values.length);
  return dec;
}
