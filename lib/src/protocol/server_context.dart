// Carries server-negotiated state into column decode/encode.
// Used by DateTime/DateTime64 for timezone application, by Dynamic / JSON
// for flat-vs-deprecated wire-format selection, and by future column types.

import 'server_version.dart';

class ServerContext {
  final int revision;
  final int versionMajor;
  final int versionMinor;
  final int versionPatch;
  final String timezone; // server-default timezone (IANA name, e.g. "UTC")
  final String? userTimezone; // per-query override via WithUserLocation

  const ServerContext({
    this.revision = 0,
    this.versionMajor = 0,
    this.versionMinor = 0,
    this.versionPatch = 0,
    this.timezone = 'UTC',
    this.userTimezone,
  });

  // Effective timezone for DateTime decoding: userTimezone wins if set.
  String get effectiveTimezone => userTimezone ?? timezone;

  // The server version as a comparable value object.
  ServerVersion get version =>
      ServerVersion(versionMajor, versionMinor, versionPatch);

  // ClickHouse 25.6+ uses the flat (v3) serialization for Dynamic/JSON.
  bool get supportsFlatDynamicJSON => version >= const ServerVersion(25, 6);

  ServerContext withUserTimezone(String? tz) => ServerContext(
        revision: revision,
        versionMajor: versionMajor,
        versionMinor: versionMinor,
        versionPatch: versionPatch,
        timezone: timezone,
        userTimezone: tz,
      );
}

// Module-level default used when no context is plumbed through (e.g. when a
// column is constructed directly for tests). Always points to a UTC, revision-0
// context. Real connection paths populate from `ServerHandshake`.
const ServerContext defaultServerContext = ServerContext();
