// Tuple(T1,T2,...) or Tuple(name1 T1, name2 T2,...) — N columns decoded/encoded sequentially.

import '../protocol/buffer.dart';
import '../protocol/reader.dart';
import '../protocol/server_context.dart';
import 'column.dart';
import 'map_column.dart' show splitTopLevelParams;
import 'registry.dart';

class TupleColumn extends Column<Object?> {
  @override
  final String name;

  final String _typeName;
  final List<Column<Object?>> _columns;
  final List<String> _fieldNames; // empty string = unnamed field
  final bool _isNamed;

  TupleColumn(this.name, this._typeName, this._columns, this._fieldNames)
      : _isNamed = _fieldNames.isNotEmpty &&
            _fieldNames.every((n) => n.isNotEmpty);

  static TupleColumn parse(
    String typeName,
    String columnName, [
    ServerContext sc = defaultServerContext,
  ]) {
    final inner = typeName.substring('Tuple('.length, typeName.length - 1);
    final parts = splitTopLevelParams(inner);
    if (parts.isEmpty) {
      throw ArgumentError('clickhouse: empty Tuple type "$typeName"');
    }
    final columns = <Column<Object?>>[];
    final names = <String>[];
    for (final part in parts) {
      // Named element: "fieldname TypeName" — name has no '('
      final spaceIdx = part.indexOf(' ');
      if (spaceIdx > 0 && !part.substring(0, spaceIdx).contains('(')) {
        var fieldName = part.substring(0, spaceIdx).trim();
        // Strip backticks (`my col` → my col) and unescape the field name.
        if (fieldName.length >= 2 &&
            fieldName.startsWith('`') &&
            fieldName.endsWith('`')) {
          fieldName = fieldName
              .substring(1, fieldName.length - 1)
              .replaceAll(r'\`', '`')
              .replaceAll(r'\\', r'\');
        }
        final fieldType = part.substring(spaceIdx + 1).trim();
        names.add(fieldName);
        columns.add(columnFromType(fieldType, fieldName, sc));
      } else {
        names.add('');
        columns.add(columnFromType(part, columnName, sc));
      }
    }
    return TupleColumn(columnName, typeName, columns, names);
  }

  @override
  String get type => _typeName;

  @override
  int get rowCount => _columns.isEmpty ? 0 : _columns.first.rowCount;

  List<Column<Object?>> get columns => _columns;
  List<String> get fieldNames => _fieldNames;
  bool get isNamed => _isNamed;

  @override
  Future<void> decode(ClickHouseReader reader, int rows) async {
    for (final col in _columns) {
      await col.decode(reader, rows);
    }
  }

  @override
  void encode(ClickHouseBuffer buffer) {
    for (final col in _columns) {
      col.encode(buffer);
    }
  }

  @override
  Object? valueAt(int i) {
    if (_isNamed) {
      final result = <String, Object?>{};
      for (int j = 0; j < _columns.length; j++) {
        result[_fieldNames[j]] = _columns[j].valueAt(i);
      }
      return result;
    }
    return List.generate(_columns.length, (j) => _columns[j].valueAt(i));
  }

  @override
  void reset() {
    for (final col in _columns) {
      col.reset();
    }
  }

  @override
  void addValue(Object? value) {
    if (value is Map) {
      if (_isNamed) {
        // Validate every required field is present.
        for (final n in _fieldNames) {
          if (!value.containsKey(n)) {
            throw ArgumentError(
                'Tuple "$name": missing required field "$n" in map value');
          }
        }
      } else if (value.length != _columns.length) {
        throw ArgumentError(
            'Tuple "$name": map size ${value.length} does not match column count ${_columns.length}');
      }
      for (int i = 0; i < _columns.length; i++) {
        final key = _isNamed ? _fieldNames[i] : '$i';
        _columns[i].addValue(value[key]);
      }
    } else if (value is List) {
      if (value.length != _columns.length) {
        throw ArgumentError(
            'Tuple "$name": list size ${value.length} does not match column count ${_columns.length}');
      }
      for (int i = 0; i < _columns.length; i++) {
        _columns[i].addValue(value[i]);
      }
    } else if (value == null) {
      // Null tuple — append null to every sub-column.
      for (final col in _columns) {
        col.addValue(null);
      }
    } else {
      throw ArgumentError(
          'Tuple "$name" expects Map / List / null, got ${value.runtimeType}');
    }
  }

  @override
  Future<void> readStatePrefix(ClickHouseReader reader) async {
    for (final col in _columns) {
      await col.readStatePrefix(reader);
    }
  }

  @override
  void writeStatePrefix(ClickHouseBuffer buffer) {
    for (final col in _columns) {
      col.writeStatePrefix(buffer);
    }
  }
}
