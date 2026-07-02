// unit round-trip.
import 'dart:typed_data';

import 'package:test/test.dart';

import 'round_trip.dart';

void main() {
  test('FixedString(4) round-trips and null-pads short values', () async {
    final dec = await roundTripColumn('FixedString(4)', ['abcd', 'ab']);
    expect(dec.rowCount, equals(2));
    final a = dec.valueAt(0) as Uint8List;
    final b = dec.valueAt(1) as Uint8List;
    expect(a.length, equals(4));
    expect(String.fromCharCodes(a), equals('abcd'));
    // Short value is right-padded with NUL to width 4.
    expect(b.length, equals(4));
    expect(String.fromCharCodes(b.sublist(0, 2)), equals('ab'));
    expect(b[2], equals(0));
    expect(b[3], equals(0));
  });
}
