
import 'package:meta/meta.dart';
import 'constants.dart';
import 'reader.dart';

@immutable
class Progress {
  final int rows;
  final int bytes;
  final int totalRows;
  final int wroteRows;
  final int wroteBytes;
  // Elapsed time in nanoseconds. Dart's [Duration] only goes down to
  // microseconds, so this field preserves the trailing nanos that the
  // [elapsed] getter drops.
  final int elapsedNanoseconds;

  const Progress({
    required this.rows,
    required this.bytes,
    required this.totalRows,
    required this.wroteRows,
    required this.wroteBytes,
    required this.elapsedNanoseconds,
  });
  @override
  bool operator ==(Object other) =>
      other is Progress &&
      rows == other.rows &&
      bytes == other.bytes &&
      totalRows == other.totalRows &&
      wroteRows == other.wroteRows &&
      wroteBytes == other.wroteBytes &&
      elapsedNanoseconds == other.elapsedNanoseconds;

  @override
  int get hashCode => Object.hash(rows, bytes, totalRows, wroteRows, wroteBytes, elapsedNanoseconds);


  // Convenience: truncated to microseconds. Use [elapsedNanoseconds] for the
  // full server-reported precision.
  Duration get elapsed => Duration(microseconds: elapsedNanoseconds ~/ 1000);

  @override
  String toString() =>
      'Progress(rows=$rows, bytes=$bytes, totalRows=$totalRows, elapsedNs=$elapsedNanoseconds)';
}

Future<Progress> decodeProgress(ClickHouseReader reader, int revision) async {
  final rows = await reader.readUVarInt();
  final bytes = await reader.readUVarInt();
  final totalRows = await reader.readUVarInt();

  int wroteRows = 0;
  int wroteBytes = 0;
  if (revision >= dbmsMinRevisionWithClientWriteInfo) {
    wroteRows = await reader.readUVarInt();
    wroteBytes = await reader.readUVarInt();
  }

  int elapsedNs = 0;
  if (revision >= dbmsMinProtocolVersionWithServerQueryTimeInProgress) {
    elapsedNs = await reader.readUVarInt();
  }

  return Progress(
    rows: rows,
    bytes: bytes,
    totalRows: totalRows,
    wroteRows: wroteRows,
    wroteBytes: wroteBytes,
    elapsedNanoseconds: elapsedNs,
  );
}
