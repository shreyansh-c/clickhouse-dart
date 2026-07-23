import 'package:test/test.dart';
import 'package:clickhouse/clickhouse.dart';
import 'package:clickhouse/src/column/registry.dart';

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

  group('common ClickHouseError supertype', () {
    test('every driver error is a ClickHouseError and an Exception', () {
      final errors = <Object>[
        OpError('op', 'c', 'e'),
        const ColumnConverterError(op: 'o', from: 'a', to: 'b'),
        BlockError('op', 'c', 'e'),
        const ErrAcquireConnTimeout(),
        const ErrConnectionClosed(),
        ErrBatchAlreadySent(),
        ErrBatchInvalid(),
        ErrBatchNotSent(),
        const ErrBindMixedParamsFormats(),
        const ErrServerUnexpectedData(),
        const ErrUnsupportedServerRevision(),
        const BatchAbortedException(),
        const ErrAcquireConnNoAddress(),
        const QueryCancelledException(),
      ];
      for (final e in errors) {
        expect(e, isA<ClickHouseError>(), reason: '${e.runtimeType}');
        expect(e, isA<Exception>(), reason: '${e.runtimeType}');
      }
    });

    test('batch sentinels remain StateErrors (back-compat)', () {
      expect(ErrBatchAlreadySent(), isA<StateError>());
      expect(ErrBatchInvalid(), isA<StateError>());
    });
  });

  group('toString rendering', () {
    test('OpError / BlockError omit an empty column name', () {
      expect(OpError('op', '', 'boom').toString(),
          equals('clickhouse [op]: boom'));
      expect(BlockError('decode', '', 'boom').toString(),
          equals('clickhouse [block-decode]: boom'));
    });

    test('sentinel messages', () {
      expect(const ErrConnectionClosed().toString(),
          contains('connection is closed'));
      expect(const ErrBindMixedParamsFormats().toString(), contains('mixed'));
      expect(const ErrServerUnexpectedData().toString(),
          contains('Unexpected packet'));
      expect(const ErrUnsupportedServerRevision().toString(),
          contains('unsupported server revision'));
      expect(const BatchAbortedException().toString(), contains('batch aborted'));
      expect(const ErrAcquireConnNoAddress().toString(),
          contains('no valid address'));
      expect(const QueryCancelledException().toString(),
          contains('query cancelled'));
    });
  });
}
