import 'package:meta/meta.dart';

/// A ClickHouse server version (`major.minor.patch`) as a comparable value
/// object.
///
/// Lets version gates read as `version >= const ServerVersion(25, 6)` instead
/// of hand-rolled `major > 25 || (major == 25 && minor >= 6)` arithmetic.
@immutable
class ServerVersion implements Comparable<ServerVersion> {
  final int major;
  final int minor;
  final int patch;

  const ServerVersion(this.major, [this.minor = 0, this.patch = 0]);

  @override
  int compareTo(ServerVersion other) {
    final byMajor = major.compareTo(other.major);
    if (byMajor != 0) return byMajor;
    final byMinor = minor.compareTo(other.minor);
    if (byMinor != 0) return byMinor;
    return patch.compareTo(other.patch);
  }

  bool operator >(ServerVersion other) => compareTo(other) > 0;
  bool operator >=(ServerVersion other) => compareTo(other) >= 0;
  bool operator <(ServerVersion other) => compareTo(other) < 0;
  bool operator <=(ServerVersion other) => compareTo(other) <= 0;

  @override
  bool operator ==(Object other) =>
      other is ServerVersion &&
      major == other.major &&
      minor == other.minor &&
      patch == other.patch;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}
