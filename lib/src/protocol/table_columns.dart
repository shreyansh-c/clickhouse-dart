// Server packet `ServerTableColumns` (byte 11) carries a pair of strings —
// historically the table name and the column-list DDL — used by distributed
// queries and certain DDL flows. We decode the pair and expose a structured
// value so callers can inspect it if they wire a hook in.

import 'reader.dart';

class TableColumns {
  final String first;
  final String second;

  const TableColumns({required this.first, required this.second});

  @override
  String toString() => 'TableColumns(first=$first, second=$second)';
}

Future<TableColumns> decodeTableColumns(ClickHouseReader reader) async {
  final first = await reader.readString();
  final second = await reader.readString();
  return TableColumns(first: first, second: second);
}
