// Block holds a set of named columns and knows how to encode/decode itself.

import '../column/column.dart';
import '../column/registry.dart';
import 'buffer.dart';
import 'constants.dart';
import 'reader.dart';
import 'server_context.dart';

class Block {
  final List<String> columnNames;
  final List<Column<Object?>> columns;

  Block({
    List<String>? columnNames,
    List<Column<Object?>>? columns,
  })  : columnNames = columnNames ?? [],
        columns = columns ?? [];

  int get rows => columns.isEmpty ? 0 : columns.first.rowCount;

  // Adds a new column to this block (used by ExternalTable to build schema).
  void addColumn(String colName, Column<Object?> col) {
    columnNames.add(colName);
    columns.add(col);
  }

  // Reset clears all column data so the block can be re-used (5D-37).
  void reset() {
    for (final col in columns) {
      col.reset();
    }
  }

  // Encodes the block: BlockInfo (only when revision > 0), column count, row
  // count, then each column's name, type, and data.
  void encode(ClickHouseBuffer buf, int revision) {
    if (revision > 0) {
      _encodeBlockInfo(buf);
    }
    buf.writeUVarInt(columns.length);
    buf.writeUVarInt(rows);
    for (int i = 0; i < columns.length; i++) {
      final col = columns[i];
      buf.writeString(columnNames[i]);
      buf.writeString(col.type);
      if (revision >= dbmsMinRevisionWithCustomSerialization) {
        buf.writeBool(false); // has_custom_serialization = false
      }
      col.writeStatePrefix(buf);
      col.encode(buf);
    }
  }

  // Decodes a block: header, then each column's name, type, and data.
  static Future<Block> decode(
    ClickHouseReader reader,
    int revision, {
    ServerContext sc = defaultServerContext,
  }) async {
    if (revision > 0) {
      await _decodeBlockInfo(reader);
    }

    final numCols = await reader.readUVarInt();
    final numRows = await reader.readUVarInt();

    if (numRows > 1000000000) {
      throw Exception('clickhouse: block has more than 1 billion rows — aborting to prevent OOM');
    }

    final columnNames = <String>[];
    final columns = <Column<Object?>>[];

    for (int i = 0; i < numCols; i++) {
      final colName = await reader.readString();
      final colType = await reader.readString();

      bool hasCustom = false;
      if (revision >= dbmsMinRevisionWithCustomSerialization) {
        hasCustom = await reader.readBool();
      }
      if (hasCustom) {
        throw Exception(
            'clickhouse: custom serialization for column "$colName" is not supported');
      }

      final col = columnFromType(colType, colName, sc);
      if (numRows > 0) {
        await col.readStatePrefix(reader);
        await col.decode(reader, numRows);
      }

      columnNames.add(colName);
      columns.add(col);
    }

    return Block(columnNames: columnNames, columns: columns);
  }
}

// Encodes the BlockInfo preamble.
// Fixed sequence: field_num=1, is_overflows=false, field_num=2, bucket_num=-1, end=0
void _encodeBlockInfo(ClickHouseBuffer buf) {
  buf.writeUVarInt(1); // field num
  buf.writeBool(false); // is_overflows
  buf.writeUVarInt(2); // field num
  buf.writeInt32(-1); // bucket_num
  buf.writeUVarInt(0); // end
}

// Decodes (drains) the fixed BlockInfo fields
Future<void> _decodeBlockInfo(ClickHouseReader reader) async {
  await reader.readUVarInt(); // field num (1)
  await reader.readBool(); // is_overflows
  await reader.readUVarInt(); // field num (2)
  await reader.readInt32(); // bucket_num
  await reader.readUVarInt(); // end (0)
}
