import 'dart:math';
import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';
import 'package:test/test.dart';

void main() {
  test('a narrow table fits in the gap of a wide one', () {
    final DataSection(:bytes) = NativeObject(
      TextSection(Uint8List(0), const {}, const []),
      tables: {
        'many': {0: 'a', 1: 'a', 2: 'a'},
        'wide': {0: 'b', 4: 'b'},
      },
    ).constants;
    expect(bytes, hasLength(5 * 4));
  });

  test('small constants lie between the places of tables', () {
    Uint8List filled(int length, int value) =>
        Uint8List(length)..fillRange(0, length, value);
    final data = {
      'large': filled(100, 1),
      'ten': filled(10, 2),
      'six': filled(6, 3),
      'eight': filled(8, 4),
      'other': filled(8, 5),
    };
    final DataSection(:offsets, :bytes, :differences, :parts) = NativeObject(
      TextSection(Uint8List(0), const {}, const []),
      constants: data,
      // It is filled in later, which keeps all else.
      buildIdSymbol: 'id',
      alignment: 8,
      tables: {
        // Free are four places from index one on and five from index six on.
        'table': {0: 'a', 5: 'b', 11: 'c'},
      },
    ).constants;
    expect(parts, data);
    final taken = <int>{
      for (final d in differences)
        for (var i = 0; i < 4; i++) d.offset + i,
    };
    expect(taken, hasLength(3 * 4));
    final first = taken.reduce(min);
    expect(
      offsets.keys.where((name) => offsets[name]! > first),
      unorderedEquals(['ten', 'eight', 'other']),
    );
    data.forEach((name, part) {
      final at = offsets[name]!;
      expect(at % 8, 0, reason: name);
      expect(bytes.sublist(at, at + part.length), part, reason: name);
      for (var i = 0; i < part.length; i++) {
        expect(taken.add(at + i), isTrue, reason: name);
      }
    });
  });

  test('tables with the same functions share an address in the section', () {
    const tables = {
      'few': {9: 'a', 10: 'b'},
      'all': {8: 'f', 9: 'a', 10: 'b', 11: 'c', 12: 'd', 40: 'e'},
      'part': {9: 'a', 10: 'b', 11: 'c', 12: 'd', 30: 'g'},
      'other': {9: 'a', 10: 'b', 11: 'c', 12: 'd', 40: 'g'},
    };
    final DataSection(:offsets, :differences, :bytes) = NativeObject(
      TextSection(Uint8List(0), const {}, const []),
      tables: tables,
    ).constants;
    expect(offsets['part'], offsets['all']);
    expect({...offsets.values}, hasLength(3));
    expect(offsets.values, everyElement(inInclusiveRange(0, bytes.length)));
    final found = {for (final d in differences) d.offset: d};
    expect(found, hasLength(2 + 7 + 5));
    tables.forEach((name, targets) {
      targets.forEach((i, target) {
        final at = found[offsets[name]! + 4 * i]!;
        expect((offsets[at.base], at.target), (offsets[name], target));
      });
    });
  });
}
