// Encodes a ClientQuery packet including client_info, settings, and parameters.

import 'dart:io';
import 'dart:typed_data';

import 'buffer.dart';
import 'constants.dart';

// Encodes a ClientQuery packet (query id, client info, settings, body).
void encodeQuery({
  required ClickHouseBuffer buf,
  required String queryId,
  required String body,
  required int revision,
  bool compress = false,
  String quotaKey = '',
  String initialUser = '',
  String initialAddress = '[::1]:0',
  String? clientNameOverride,
  String? traceId,
  String? spanId,
  String? traceState,
  int? traceFlags,
  Map<String, Object?> settings = const {},
  Map<String, String> parameters = const {},
}) {
  buf.writeString(queryId);
  _encodeClientInfo(
    buf,
    revision: revision,
    quotaKey: quotaKey,
    initialUser: initialUser,
    initialAddress: initialAddress,
    clientNameOverride: clientNameOverride,
    traceId: traceId,
    spanId: spanId,
    traceState: traceState,
    traceFlags: traceFlags,
  );
  _encodeSettings(buf, revision: revision, settings: settings);

  // empty string = end of settings list
  buf.writeString('');

  if (revision >= dbmsMinRevisionWithInterserverSecret) {
    buf.writeString(''); // interserver secret
  }

  buf.writeByte(stateComplete); // state = Complete (2)
  buf.writeBool(compress); // LZ4 compression flag

  buf.writeString(body);

  if (revision >= dbmsMinProtocolVersionWithParameters) {
    _encodeParameters(buf, parameters: parameters);
    // empty string = end of parameters list
    buf.writeString('');
  }
}

// A query setting value with explicit wire semantics. A plain value passed in
// the settings map (int/bool/String) is treated as an [ImportantSetting].
sealed class Setting {
  const Setting();

  // Wraps a raw settings-map value: an existing [Setting] passes through;
  // anything else becomes an [ImportantSetting].
  factory Setting.from(Object? value) =>
      value is Setting ? value : ImportantSetting(value);
}

// Marks a setting as "important" (is_important = true). ClickHouse fails if it
// doesn't recognise the setting. This is the default for plain values.
final class ImportantSetting extends Setting {
  final Object? value;
  const ImportantSetting(this.value);
}

// Marks a setting as "custom" (is_important = false, is_custom = true). Custom
// settings are passed to ClickHouse and forwarded to MergeTree without validation.
final class CustomSetting extends Setting {
  final String value;
  const CustomSetting(this.value);
}

const int _settingFlagImportant = 0x01;
const int _settingFlagCustom = 0x02;

// _encodeSettings — write key/value pairs terminated by empty string key.
// Regular settings default to Important=true; only `CustomSetting` flips
// Important off.
void _encodeSettings(
  ClickHouseBuffer buf, {
  required int revision,
  required Map<String, Object?> settings,
}) {
  for (final entry in settings.entries) {
    buf.writeString(entry.key);
    final setting = Setting.from(entry.value);
    if (revision > dbmsMinRevisionWithSettingsSerializedAsStrings) {
      // New format: flags varint + string value.
      switch (setting) {
        case CustomSetting(:final value):
          // Custom settings flow through Field::restoreFromDump; not important.
          buf.writeUVarInt(_settingFlagCustom);
          buf.writeString("'${value.replaceAll("'", "\\'")}'");
        case ImportantSetting(:final value):
          buf.writeUVarInt(_settingFlagImportant);
          buf.writeString(value.toString());
      }
    } else {
      // Old protocol: only int and bool are supported.
      final raw = switch (setting) {
        ImportantSetting(:final value) => value,
        CustomSetting(:final value) => value,
      };
      if (raw is int) {
        buf.writeUVarInt(raw);
      } else if (raw is bool) {
        buf.writeUVarInt(raw ? 1 : 0);
      } else {
        throw ArgumentError(
            'query setting "${entry.key}" has unsupported data type ${raw.runtimeType} '
            'for old protocol (revision $revision)');
      }
    }
  }
}

// _encodeParameters — query parameters as custom settings entries.
// Each parameter is encoded with settingFlagCustom (0x02) and field-dump format.
void _encodeParameters(
  ClickHouseBuffer buf, {
  required Map<String, String> parameters,
}) {
  for (final entry in parameters.entries) {
    buf.writeString(entry.key);
    buf.writeUVarInt(0x02); // settingFlagCustom
    // Field dump: string values wrapped in single quotes. Both backslashes and
    // single quotes must be escaped (backslash first): the server reads the dump
    // back with its quoted-string reader, where a bare backslash starts an escape
    // sequence, so an unescaped one corrupts the value or makes it unparseable.
    // Mirrors clickhouse-go's fieldDumpEscaper (Field::restoreFromDump).
    final escaped =
        entry.value.replaceAll('\\', '\\\\').replaceAll("'", "\\'");
    buf.writeString("'$escaped'");
  }
}

// Encodes the ClientInfo section of a query.
void _encodeClientInfo(
  ClickHouseBuffer buf, {
  required int revision,
  String quotaKey = '',
  String initialUser = '',
  String initialAddress = '[::1]:0',
  String? clientNameOverride,
  String? traceId,
  String? spanId,
  String? traceState,
  int? traceFlags,
}) {
  buf.writeByte(clientQueryInitial); // initial query

  buf.writeString(initialUser); // initial_user
  buf.writeString(''); // initial_query_id
  buf.writeString(initialAddress); // initial_address

  if (revision >= dbmsMinProtocolVersionWithInitialQueryStartTime) {
    buf.writeInt64(0); // initial_query_start_time_microseconds
  }

  buf.writeByte(1); // interface = TCP (1)

  buf.writeString(Platform.environment['USER'] ?? ''); // os_user
  buf.writeString(Platform.localHostname); // client_hostname
  buf.writeString(clientNameOverride ?? clientName); // client_name
  buf.writeUVarInt(clientVersionMajor);
  buf.writeUVarInt(clientVersionMinor);
  buf.writeUVarInt(clientTcpProtocolVersion);

  if (revision >= dbmsMinRevisionWithQuotaKeyInClientInfo) {
    buf.writeString(quotaKey);
  }
  if (revision >= dbmsMinProtocolVersionWithDistributedDepth) {
    buf.writeUVarInt(0); // distributed_depth
  }
  if (revision >= dbmsMinRevisionWithVersionPatch) {
    buf.writeUVarInt(0); // version_patch (client patch, 0 for now)
  }
  if (revision >= dbmsMinRevisionWithOpentelemetry) {
    // OpenTelemetry span context.
    // trace_id and span_id as little-endian 64-bit halves, with the upstream
    // bug-workaround byte-swap (see issue ClickHouse#34369).
    if (traceId != null &&
        spanId != null &&
        traceId.length == 32 &&
        spanId.length == 16) {
      buf.writeByte(1);
      final tid = _hexToBytes(traceId); // 16 bytes
      _swap64(tid);
      buf.writeRaw(tid);
      final sid = _hexToBytes(spanId); // 8 bytes
      _swap64(sid);
      buf.writeRaw(sid);
      buf.writeString(traceState ?? '');
      buf.writeByte((traceFlags ?? 0) & 0xFF);
    } else {
      buf.writeByte(0); // no span
    }
  }
  if (revision >= dbmsMinRevisionWithParallelReplicas) {
    buf.writeUVarInt(0); // collaborate_with_initiator
    buf.writeUVarInt(0); // count_participating_replicas
    buf.writeUVarInt(0); // number_of_current_replica
  }
}

Uint8List _hexToBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (int i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

void _swap64(Uint8List b) {
  // Big-endian → little-endian swap of each 8-byte chunk (.
  for (int i = 0; i + 8 <= b.length; i += 8) {
    for (int j = 0; j < 4; j++) {
      final t = b[i + j];
      b[i + j] = b[i + 7 - j];
      b[i + 7 - j] = t;
    }
  }
}
