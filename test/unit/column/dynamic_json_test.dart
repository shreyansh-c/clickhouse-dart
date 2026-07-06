// Unit round-trip coverage for Dynamic (v1 legacy + v3 flat) and JSON.
// v3 serialization kicks in for server version >= 25.6, so those cases pass a
// 25.6 ServerContext; the default context exercises the legacy (v1) path.
import 'package:clickhouse_dart/src/protocol/server_context.dart';
import 'package:test/test.dart';

import 'round_trip.dart';

const _v3 = ServerContext(versionMajor: 25, versionMinor: 6);

void main() {
  group('Dynamic', () {
    test('v1 (legacy) round-trips mixed types incl. null', () async {
      final c = await roundTripColumn('Dynamic', [42, 'x', true, 3.5, null]);
      expect([for (var i = 0; i < 5; i++) c.valueAt(i)],
          equals([42, 'x', true, 3.5, null]));
    });

    test('v3 (flat) round-trips mixed types incl. null', () async {
      final c =
          await roundTripColumn('Dynamic', [42, 'x', true, 3.5, null], sc: _v3);
      expect([for (var i = 0; i < 5; i++) c.valueAt(i)],
          equals([42, 'x', true, 3.5, null]));
    });
  });

  // NOTE: our encoder always writes JSON in v1 String-mode (smallest wire
  // form), so a round-trip returns the string form. The v3 Object-mode *decode*
  // (which returns a Map) only triggers on real server bytes and is covered by
  // the JSON integration test, not here.
  group('JSON (string-mode write/read)', () {
    test('a JSON string round-trips verbatim', () async {
      final c = await roundTripColumn('JSON', ['{"a":1,"b":"hi"}', 'null']);
      expect(c.valueAt(0), equals('{"a":1,"b":"hi"}'));
      expect(c.valueAt(1), equals('null'));
    });

    test('a Map value is stringified on write', () async {
      final c = await roundTripColumn('JSON', [
        {'x': 1}
      ]);
      expect(c.valueAt(0), equals('{x: 1}')); // Map.toString()
    });

    test('null becomes the JSON null literal', () async {
      final c = await roundTripColumn('JSON', [null]);
      expect(c.valueAt(0), equals('null'));
    });

    test("Object('json') legacy alias resolves and round-trips", () async {
      final c = await roundTripColumn("Object('json')", ['{"x":1}']);
      expect(c.valueAt(0), equals('{"x":1}'));
    });

    test('typed-path JSON(...) type string parses without error', () async {
      // Exercises the JSON(path Type, ...) parser incl. backtick paths and
      // max_dynamic_paths/SKIP hints (all ignored).
      final c = await roundTripColumn(
          'JSON(a Int32, `b.c` String, max_dynamic_paths=16, SKIP x)',
          ['{"a":1}']);
      expect(c.type, startsWith('JSON('));
      expect(c.valueAt(0), equals('{"a":1}'));
    });
  });
}
