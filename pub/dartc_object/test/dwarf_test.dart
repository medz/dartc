import 'dart:typed_data';

import 'package:dartc_object/dwarf.dart';
import 'package:dartc_object/elf.dart';
import 'package:test/test.dart';

void main() {
  test('a line is unknown wherever another of its function stands', () {
    Uint8List file(List<SourcePlace> places) => writeDebugFile(
      ElfMachine.x64,
      length: 9,
      starts: [0],
      names: ['one'],
      calls: [4],
      found: [1],
      places: places,
      section: '.calls',
      bytes: Uint8List(0),
    );
    final apart = file([
      ('one (a.dart', 10, 0, 2),
      ('two (a.dart', 20, 0, 3),
      ('one (a.dart', 30, 0, 0),
    ]);
    expect(apart, file([('one (a.dart', 10, 0, 2), ('one (a.dart', 30, 0, 0)]));
    expect(
      apart,
      isNot(file([('one (a.dart', 10, 0, 2), ('two (a.dart', 20, 0, 0)])),
    );
  });
}
