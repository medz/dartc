import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';
import 'package:test/test.dart';

void main() {
  test('a wide table comes first only if it saves space', () {
    int bytes(List<int> many, List<int> wide) => NativeObject(
      TextSection(Uint8List(0), const {}, const []),
      tables: {
        'many': {for (final i in many) i: 'a'},
        'wide': {for (final i in wide) i: 'b'},
      },
    ).constants.bytes.length;

    // Three adjacent words fit between the two ends of the wide table.
    expect(bytes([0, 1, 2], [0, 4]), 5 * 4);
    // Here the wide table fits best starting at the gap at index three.
    expect(bytes([0, 1, 2, 4], [0, 3, 6]), 10 * 4);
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
