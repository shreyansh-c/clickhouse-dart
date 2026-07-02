
import 'reader.dart';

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
