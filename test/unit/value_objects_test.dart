// Value-object hygiene: ServerVersion ordering + == / hashCode on the
// result/stats value types.
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:test/test.dart';

void main() {
  group('ServerVersion', () {
    test('compares major.minor.patch in order', () {
      expect(const ServerVersion(25, 6) > const ServerVersion(25, 5), isTrue);
      expect(const ServerVersion(26) > const ServerVersion(25, 99), isTrue);
      expect(const ServerVersion(25, 6, 1) > const ServerVersion(25, 6), isTrue);
      expect(const ServerVersion(24, 3) < const ServerVersion(25), isTrue);
      expect(const ServerVersion(25, 6) >= const ServerVersion(25, 6), isTrue);
      expect(const ServerVersion(25, 6) <= const ServerVersion(25, 6), isTrue);
    });

    test('defaults minor/patch to 0', () {
      expect(const ServerVersion(25), equals(const ServerVersion(25, 0, 0)));
    });

    test('value equality + hashCode', () {
      expect(const ServerVersion(25, 6, 3),
          equals(const ServerVersion(25, 6, 3)));
      expect(const ServerVersion(25, 6, 3).hashCode,
          equals(const ServerVersion(25, 6, 3).hashCode));
      expect(const ServerVersion(25, 6), isNot(equals(const ServerVersion(25, 7))));
    });

    test('sorts via Comparable', () {
      final versions = [
        const ServerVersion(25, 6),
        const ServerVersion(24, 3),
        const ServerVersion(26, 1),
        const ServerVersion(25, 6, 2),
      ]..sort();
      expect(versions.map((v) => v.toString()).toList(),
          equals(['24.3.0', '25.6.0', '25.6.2', '26.1.0']));
    });

    test('toString is dotted', () {
      expect(const ServerVersion(25, 6, 3).toString(), equals('25.6.3'));
    });
  });

  group('value equality', () {
    test('ColumnType == and hashCode', () {
      const a = ColumnType(
          name: 'x', databaseTypeName: 'Int32', nullable: false);
      const b = ColumnType(
          name: 'x', databaseTypeName: 'Int32', nullable: false);
      const c = ColumnType(
          name: 'x', databaseTypeName: 'Nullable(Int32)', nullable: true);
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });

    test('PoolStats == and hashCode', () {
      const a = PoolStats(open: 2, idle: 1, maxOpen: 10, maxIdle: 5, waiters: 0);
      const b = PoolStats(open: 2, idle: 1, maxOpen: 10, maxIdle: 5, waiters: 0);
      const c = PoolStats(open: 3, idle: 1, maxOpen: 10, maxIdle: 5, waiters: 0);
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });

    test('Progress == and hashCode', () {
      const a = Progress(
          rows: 10,
          bytes: 100,
          totalRows: 10,
          wroteRows: 0,
          wroteBytes: 0,
          elapsedNanoseconds: 5);
      const b = Progress(
          rows: 10,
          bytes: 100,
          totalRows: 10,
          wroteRows: 0,
          wroteBytes: 0,
          elapsedNanoseconds: 5);
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(const Progress(
          rows: 11,
          bytes: 100,
          totalRows: 10,
          wroteRows: 0,
          wroteBytes: 0,
          elapsedNanoseconds: 5))));
    });

    test('ProfileInfo == and hashCode', () {
      const a = ProfileInfo(
          rows: 1,
          bytes: 2,
          blocks: 1,
          appliedLimit: false,
          rowsBeforeLimit: 0,
          calculatedRowsBeforeLimit: false);
      const b = ProfileInfo(
          rows: 1,
          bytes: 2,
          blocks: 1,
          appliedLimit: false,
          rowsBeforeLimit: 0,
          calculatedRowsBeforeLimit: false);
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(
          a,
          isNot(equals(const ProfileInfo(
              rows: 9,
              bytes: 2,
              blocks: 1,
              appliedLimit: false,
              rowsBeforeLimit: 0,
              calculatedRowsBeforeLimit: false))));
    });

    test('ServerHandshake == / hashCode / empty / version', () {
      const a = ServerHandshake(
          name: 'CH',
          displayName: 'd',
          versionMajor: 25,
          versionMinor: 6,
          versionPatch: 1,
          revision: 54460,
          timezone: 'UTC');
      const b = ServerHandshake(
          name: 'CH',
          displayName: 'd',
          versionMajor: 25,
          versionMinor: 6,
          versionPatch: 1,
          revision: 54460,
          timezone: 'UTC');
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(const ServerHandshake.empty())));
      expect(a.version, equals(const ServerVersion(25, 6, 1)));
      expect(a.toString(), contains('CH'));
    });
  });
}
