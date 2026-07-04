
import 'package:meta/meta.dart';
import 'reader.dart';

@immutable
class ProfileInfo {
  final int rows;
  final int bytes;
  final int blocks;
  final bool appliedLimit;
  final int rowsBeforeLimit;
  final bool calculatedRowsBeforeLimit;

  const ProfileInfo({
    required this.rows,
    required this.bytes,
    required this.blocks,
    required this.appliedLimit,
    required this.rowsBeforeLimit,
    required this.calculatedRowsBeforeLimit,
  });
  @override
  bool operator ==(Object other) =>
      other is ProfileInfo &&
      rows == other.rows &&
      bytes == other.bytes &&
      blocks == other.blocks &&
      appliedLimit == other.appliedLimit &&
      rowsBeforeLimit == other.rowsBeforeLimit &&
      calculatedRowsBeforeLimit == other.calculatedRowsBeforeLimit;

  @override
  int get hashCode => Object.hash(rows, bytes, blocks, appliedLimit, rowsBeforeLimit, calculatedRowsBeforeLimit);

}

Future<ProfileInfo> decodeProfileInfo(ClickHouseReader reader) async {
  final rows = await reader.readUVarInt();
  final blocks = await reader.readUVarInt();
  final bytes = await reader.readUVarInt();
  final appliedLimit = await reader.readBool();
  final rowsBeforeLimit = await reader.readUVarInt();
  final calculatedRowsBeforeLimit = await reader.readBool();

  return ProfileInfo(
    rows: rows,
    bytes: bytes,
    blocks: blocks,
    appliedLimit: appliedLimit,
    rowsBeforeLimit: rowsBeforeLimit,
    calculatedRowsBeforeLimit: calculatedRowsBeforeLimit,
  );
}
