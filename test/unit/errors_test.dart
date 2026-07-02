import 'package:test/test.dart';
import 'package:clickhouse_dart/clickhouse_dart.dart';
import 'package:clickhouse_dart/src/column/registry.dart';

void main() {
  group('error classes', () {
    test('OpError exposes op + columnName + err', () {
      final e = OpError('addRow', 'id', 'value 42 out of range');
      expect(e.op, equals('addRow'));
      expect(e.columnName, equals('id'));
      expect(e.err, equals('value 42 out of range'));
      expect(e.toString(), contains('addRow'));
      expect(e.toString(), contains('id'));
    });

    test('ColumnConverterError formats source/target types', () {
      const e = ColumnConverterError(
        op: 'addValue',
        from: 'Map<String, dynamic>',
        to: 'Tuple(Int32, String)',
        hint: 'use a List instead',
      );
      expect(e.from, contains('Map'));
      expect(e.to, contains('Tuple'));
      expect(e.toString(), contains('use a List instead'));
    });

    test('BlockError carries column name', () {
      final e = BlockError('decode', 'value', Exception('boom'));
      expect(e.columnName, equals('value'));
      expect(e.toString(), contains('value'));
    });
  });

  group('sentinel exceptions', () {
    test('ErrAcquireConnTimeout is matchable by type', () {
      Exception? caught;
      try {
        throw const ErrAcquireConnTimeout();
      } on ErrAcquireConnTimeout catch (e) {
        caught = e;
      }
      expect(caught, isNotNull);
      expect(caught.toString(), contains('acquire connection timeout'));
    });

    test('ErrBatchAlreadySent is a StateError for back-compat', () {
      final e = ErrBatchAlreadySent();
      expect(e, isA<StateError>());
      expect(e, isA<ErrBatchAlreadySent>());
    });

    test('ErrConnectionClosed and ErrUnsupportedServerRevision match by type',
        () {
      expect(const ErrConnectionClosed(), isA<ErrConnectionClosed>());
      expect(const ErrUnsupportedServerRevision(),
          isA<ErrUnsupportedServerRevision>());
    });
  });

  group('column type guards (5D-40)', () {
    test('Nullable(Nullable(T)) is rejected', () {
      expect(
        () => columnFromType('Nullable(Nullable(String))', 'x'),
        throwsArgumentError,
      );
    });

    test('Nullable(LowCardinality(T)) is rejected', () {
      expect(
        () => columnFromType('Nullable(LowCardinality(String))', 'x'),
        throwsArgumentError,
      );
    });

    test('LowCardinality(LowCardinality(T)) is rejected', () {
      expect(
        () => columnFromType('LowCardinality(LowCardinality(String))', 'x'),
        throwsArgumentError,
      );
    });

    test('Tuple() with zero elements is rejected', () {
      expect(() => columnFromType('Tuple()', 'x'), throwsArgumentError);
    });
  });

  group('Progress (5D-1)', () {
    test('elapsedNanoseconds field preserves full precision', () {
      const p = Progress(
        rows: 1,
        bytes: 2,
        totalRows: 3,
        wroteRows: 4,
        wroteBytes: 5,
        elapsedNanoseconds: 1999999,
      );
      expect(p.elapsedNanoseconds, equals(1999999));
      expect(p.elapsed.inMicroseconds, equals(1999));
    });
  });
}
