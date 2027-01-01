import 'dart:typed_data';

import 'package:dartc_object/dwarf.dart';
import 'package:dartc_object/elf.dart';
import 'package:test/test.dart';

void main() {
  test('a line is unknown wherever another of its function stands', () {
    final apart = _fileOf([
      ('one (a.dart', 10, 0, 2),
      ('two (a.dart', 20, 0, 3),
      ('one (a.dart', 30, 0, 0),
    ]);
    expect(
      apart,
      _fileOf([('one (a.dart', 10, 0, 2), ('one (a.dart', 30, 0, 0)]),
    );
    expect(
      apart,
      isNot(_fileOf([('one (a.dart', 10, 0, 2), ('two (a.dart', 20, 0, 0)])),
    );
  });

  test('so is that of a call around it', () {
    Uint8List file(int line, int second) => _fileOf([
      ('inner (a.dart', 5, 2, 3),
      ('one (a.dart', line, 0, 0),
      ('inner (a.dart', 5, 4, 0),
      ('one (a.dart', second, 0, 0),
    ]);
    // What the line is makes no difference if it is not told.
    expect(file(10, 20), file(11, 20));
    expect(file(10, 10), isNot(file(11, 11)));
    expect(file(10, 10), isNot(file(10, 20)));

    // The call around another place can stand for several lines too.
    Uint8List further(int line) => _fileOf([
      ('inner (a.dart', 5, 2, 3),
      ('one (a.dart', line, 0, 0),
      ('two (a.dart', 6, 4, 0),
      ('one (a.dart', 10, 0, 5),
      ('one (a.dart', 20, 0, 0),
    ]);
    expect(further(10), further(11));
  });
}

Uint8List _fileOf(List<SourcePlace> places) => writeDebugFile(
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
