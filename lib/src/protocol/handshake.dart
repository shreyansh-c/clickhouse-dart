
import 'buffer.dart';
import 'constants.dart';
import 'reader.dart';

// Encodes the ClientHandshake (client name, version, protocol revision).
void encodeClientHandshake(ClickHouseBuffer buf) {
  buf.writeString(clientName);
  buf.writeUVarInt(clientVersionMajor);
  buf.writeUVarInt(clientVersionMinor);
  buf.writeUVarInt(clientTcpProtocolVersion);
}

class ServerHandshake {
  final String name;
  final String displayName;
  final int versionMajor;
  final int versionMinor;
  final int versionPatch;
  final int revision;
  final String timezone;

  const ServerHandshake({
    required this.name,
    required this.displayName,
    required this.versionMajor,
    required this.versionMinor,
    required this.versionPatch,
    required this.revision,
    required this.timezone,
  });

  // Zero-value handshake, used when the server terminates the handshake with
  // EndOfStream (no hello).
  const ServerHandshake.empty()
      : name = '',
        displayName = '',
        versionMajor = 0,
        versionMinor = 0,
        versionPatch = 0,
        revision = 0,
        timezone = 'UTC';

  @override
  String toString() =>
      '$name ($displayName) $versionMajor.$versionMinor.$versionPatch '
      'rev=$revision tz=$timezone';
}

// Decodes the ServerHandshake sent in reply to ClientHello.
Future<ServerHandshake> decodeServerHandshake(ClickHouseReader reader) async {
  final name = await reader.readString();
  final versionMajor = await reader.readUVarInt();
  final versionMinor = await reader.readUVarInt();
  final revision = await reader.readUVarInt();

  String timezone = 'UTC';
  if (revision >= dbmsMinRevisionWithServerTimezone) {
    timezone = await reader.readString();
  }

  String displayName = '';
  if (revision >= dbmsMinRevisionWithServerDisplayName) {
    displayName = await reader.readString();
  }

  int versionPatch = revision;
  if (revision >= dbmsMinRevisionWithVersionPatch) {
    versionPatch = await reader.readUVarInt();
  }

  return ServerHandshake(
    name: name,
    displayName: displayName,
    versionMajor: versionMajor,
    versionMinor: versionMinor,
    versionPatch: versionPatch,
    revision: revision,
    timezone: timezone,
  );
}
