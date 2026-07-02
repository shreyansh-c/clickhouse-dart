// Decoded from a ServerLog (packet 10) block. Each block carries N rows; the
// connection-level callback receives the full batch at once.

import 'block.dart';

class ServerLog {
  final DateTime time;
  final int timeMicroseconds;
  final String hostName;
  final String queryId;
  final int threadId;
  final int priority;
  final String source;
  final String text;

  const ServerLog({
    required this.time,
    required this.timeMicroseconds,
    required this.hostName,
    required this.queryId,
    required this.threadId,
    required this.priority,
    required this.source,
    required this.text,
  });

  @override
  String toString() =>
      '[${time.toIso8601String()}] [$priority] $source: $text';
}

// Decode a ServerLog block into a typed list, one entry per row.
List<ServerLog> decodeLogBlock(Block block) {
  final out = <ServerLog>[];
  if (block.rows == 0) return out;
  final names = block.columnNames;

  int idx(String n) => names.indexOf(n);
  final iTime = idx('event_time');
  final iTimeMicro = idx('event_time_microseconds');
  final iHost = idx('host_name');
  final iQid = idx('query_id');
  final iTid = idx('thread_id');
  final iPrio = idx('priority');
  final iSrc = idx('source');
  final iText = idx('text');

  for (int r = 0; r < block.rows; r++) {
    DateTime time;
    final raw = iTime >= 0 ? block.columns[iTime].valueAt(r) : null;
    if (raw is DateTime) {
      time = raw;
    } else if (raw is int) {
      time = DateTime.fromMillisecondsSinceEpoch(raw * 1000, isUtc: true);
    } else {
      time = DateTime.now();
    }
    int timeMicro = 0;
    if (iTimeMicro >= 0) {
      final v = block.columns[iTimeMicro].valueAt(r);
      if (v is int) timeMicro = v;
    }
    out.add(ServerLog(
      time: time,
      timeMicroseconds: timeMicro,
      hostName: iHost >= 0 ? (block.columns[iHost].valueAt(r) ?? '') as String : '',
      queryId: iQid >= 0 ? (block.columns[iQid].valueAt(r) ?? '') as String : '',
      threadId: iTid >= 0
          ? (block.columns[iTid].valueAt(r) as int? ?? 0)
          : 0,
      priority: iPrio >= 0
          ? (block.columns[iPrio].valueAt(r) as int? ?? 0)
          : 0,
      source: iSrc >= 0 ? (block.columns[iSrc].valueAt(r) ?? '') as String : '',
      text: iText >= 0 ? (block.columns[iText].valueAt(r) ?? '') as String : '',
    ));
  }
  return out;
}

class ProfileEvent {
  final String hostName;
  final DateTime currentTime;
  final int threadId;
  final String type;
  final String name;
  final int value;

  const ProfileEvent({
    required this.hostName,
    required this.currentTime,
    required this.threadId,
    required this.type,
    required this.name,
    required this.value,
  });

  @override
  String toString() => 'ProfileEvent($type/$name=$value, tid=$threadId)';
}

List<ProfileEvent> decodeProfileEventsBlock(Block block) {
  final out = <ProfileEvent>[];
  if (block.rows == 0) return out;
  final names = block.columnNames;
  int idx(String n) => names.indexOf(n);
  final iHost = idx('host_name');
  final iTime = idx('current_time');
  final iTid = idx('thread_id');
  final iType = idx('type');
  final iName = idx('name');
  final iVal = idx('value');

  for (int r = 0; r < block.rows; r++) {
    final t = iTime >= 0 ? block.columns[iTime].valueAt(r) : null;
    out.add(ProfileEvent(
      hostName: iHost >= 0 ? (block.columns[iHost].valueAt(r) ?? '') as String : '',
      currentTime: t is DateTime
          ? t
          : (t is int
              ? DateTime.fromMillisecondsSinceEpoch(t * 1000, isUtc: true)
              : DateTime.now()),
      threadId: iTid >= 0
          ? (block.columns[iTid].valueAt(r) as int? ?? 0)
          : 0,
      type: iType >= 0 ? (block.columns[iType].valueAt(r) ?? '') as String : '',
      name: iName >= 0 ? (block.columns[iName].valueAt(r) ?? '') as String : '',
      value: iVal >= 0
          ? (block.columns[iVal].valueAt(r) is int
              ? block.columns[iVal].valueAt(r) as int
              : (block.columns[iVal].valueAt(r) is BigInt
                  ? (block.columns[iVal].valueAt(r) as BigInt).toInt()
                  : 0))
          : 0,
    ));
  }
  return out;
}
