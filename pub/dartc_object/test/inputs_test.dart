import 'dart:typed_data';

import 'package:dartc_object/coff.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_object/macho.dart';
import 'package:dartc_object/macho_archive.dart';
import 'package:test/test.dart';

/// Code of other compilers is read in the formats that dartc writes as well.
void main() {
  _reads(isArm64: true);
  _reads(isArm64: false);
  _windows();
  test('a library without an index says what to do', () {
    final whole = writeElfArchive(Uint8List(8), 'a.o', const []);
    // The index is the first file, with four bytes.
    final without = Uint8List.fromList([
      ...whole.sublist(0, 8),
      ...whole.sublist(8 + 60 + 4),
    ]);
    expect(
      () => readElfInput(without, 'lib.a', .x64),
      throwsA(
        isA<ImageError>().having(
          (error) => error.message,
          'message',
          'lib.a has no index; run ranlib on it.',
        ),
      ),
    );
  });
}

/// What only objects and libraries for Windows have.
void _windows() {
  test('an import library tells where a function is', () {
    final library = writeImportLibrary(.x64, 'some.dll', const ['value']);
    final found = readCoffInput(library, 'some.lib', .x64);
    expect(
      found['value']!(),
      isA<InputImport>().having((i) => i.place, 'place', 'value@some.dll'),
    );
  });
  test('an import library can tell where the C library has malloc', () {
    final library = writeImportLibrary(.x64, 'ucrtbase.dll', const ['malloc']);
    final found = readCoffInput(library, 'ucrt.lib', .x64);
    final code = NativeObject(
      TextSection(
        Uint8List.fromList(const [0xe9, 0, 0, 0, 0]),
        const {'body': 0},
        [Relocation(1, .call32, 'malloc')],
      ),
      exports: const {'value': 'body'},
      externals: const ['malloc'],
      alignment: 4,
    );
    final own = readCoffInput(writeCoffObject(code, .x64), 'a.obj', .x64);
    final link = InputLink(
      [InputLibrary('a.obj', () => own), InputLibrary('ucrt.lib', () => found)],
      const {},
      isArm64: false,
      placeOf: (_) => null,
    );
    link.need(link.libraries.first, 'value', 'here');
    expect(link.imports.map(importedName), ['malloc@ucrtbase.dll']);
  });
  test('a call for ARM64 on Windows can go past a symbol', () {
    final code = NativeObject(
      TextSection(
        Uint8List.fromList(const [0, 0, 0, 0x94]),
        const {'body': 0},
        [Relocation(0, .call26, 'next')],
      ),
      exports: const {'value': 'body'},
      externals: const ['next'],
      alignment: 4,
    );
    for (final (word, addend) in const [(0x94000001, 4), (0x97ffffff, -4)]) {
      final object = writeCoffObject(code, .arm64);
      final data = ByteData.sublistView(object);
      data.setUint32(data.getUint32(20 + 20, .little), word, .little);
      final found = readCoffInput(object, 'a.obj', .arm64);
      final references = found['value']!().section(1).references();
      expect(references.single.addend, addend);
    }
  });
  test('a thread-local variable of Windows is refused', () {
    final object = writeCoffObject(
      NativeObject(
        TextSection(Uint8List(4), const {'body': 0}, const []),
        exports: const {'value': 'body'},
        alignment: 4,
      ),
      .x64,
    );
    // The name of the first section follows the header of the file.
    expect(String.fromCharCodes(object, 20, 25), '.text');
    object.setRange(20, 25, r'.tls$'.codeUnits);
    final found = readCoffInput(object, 'a.obj', .x64);
    expect(
      () => found['value']!().section(1),
      throwsA(
        isA<ImageError>().having(
          (error) => error.message,
          'message',
          'not supported yet: thread-local variables in a.obj.',
        ),
      ),
    );
  });
}

/// Each format gives the code of a function that calls `next` and then goes on
/// there.
void _reads({required bool isArm64}) {
  final (text, RelocationKind kind, offsets) = isArm64
      ? ([0, 0, 0, 0x94, 0, 0, 0, 0x14], .call26, [0, 4])
      : ([0xe8, 0, 0, 0, 0, 0xe9, 0, 0, 0, 0], .call32, [1, 6]);
  final code = NativeObject(
    TextSection(
      Uint8List.fromList(text),
      const {'body': 0},
      [for (final at in offsets) Relocation(at, kind, 'next')],
    ),
    exports: const {'value': 'body'},
    externals: const ['next'],
    alignment: 4,
  );
  const long = 'a_name_longer_than_sixteen_bytes.o';
  final elf = writeElfObject(code, isArm64 ? .arm64 : .x64);
  final coff = writeCoffObject(code, isArm64 ? .arm64 : .x64);
  final macho = writeMachoObject(code, isArm64 ? .arm64 : .x64, .macos);
  Map<String, InputObject Function()> readElf(Uint8List bytes) =>
      readElfInput(bytes, 'lib.a', isArm64 ? .arm64 : .x64);
  Map<String, InputObject Function()> readCoff(Uint8List bytes) =>
      readCoffInput(bytes, 'lib.a', isArm64 ? .arm64 : .x64);
  Map<String, InputObject Function()> readMacho(Uint8List bytes) =>
      readMachoInput(bytes, 'lib.a', isArm64 ? .arm64 : .x64);
  final processor = isArm64 ? 'ARM64' : 'x64';

  for (final (format, defining, name) in [
    ('an ELF object', () => readElf(elf), 'lib.a'),
    (
      'an ELF library',
      () => readElf(writeElfArchive(elf, long, const ['value'])),
      '$long in lib.a',
    ),
    ('a COFF object', () => readCoff(coff), 'lib.a'),
    (
      'a COFF library',
      () => readCoff(writeCoffArchive(coff, long, const ['value'])),
      '$long in lib.a',
    ),
    ('a Mach-O object', () => readMacho(macho), 'lib.a'),
    (
      'a Mach-O library',
      () => readMacho(writeArchive(macho, long, const ['value'])),
      '$long in lib.a',
    ),
    (
      'a universal file',
      () => readMacho(_universal(macho, isArm64: isArm64)),
      'lib.a',
    ),
  ]) {
    test('$format of $processor gives its functions', () {
      final linked = _linked(defining(), name, isArm64: isArm64);
      expect(linked.text.symbols['here'], 0);
      expect(linked.text.bytes.sublist(0, text.length), text);
      // COFF for x64 has one relocation for calls and for data.
      final same = format.startsWith('a COFF') && !isArm64
          ? RelocationKind.relative32
          : kind;
      final references = linked.text.relocations;
      expect(references.map((r) => r.offset), unorderedEquals(offsets));
      for (final r in references) {
        expect((r.kind, importedName(r.symbol), r.addend), (same, 'next', 0));
      }
    });
  }

  test('code of $processor is refused for another processor', () {
    expect(
      () => readElfInput(elf, 'a.o', isArm64 ? .x64 : .arm64),
      throwsA(isA<ImageError>()),
    );
    expect(
      () => readMachoInput(macho, 'a.o', isArm64 ? .x64 : .arm64),
      throwsA(isA<ImageError>()),
    );
  });
}

/// What a program gets of an object called [name] with the function `value`.
NativeObject _linked(
  Map<String, InputObject Function()> found,
  String name, {
  required bool isArm64,
}) {
  expect(found.keys, ['value']);
  expect(found['value']!().name, name);
  final link = InputLink(
    [InputLibrary('lib.a', () => found)],
    const {},
    isArm64: isArm64,
  );
  link.need(link.libraries.single, 'value', 'here');
  expect(link.imports.map(importedName), ['next']);
  return link.link();
}

/// A file with [object] after one for a processor of 32 bits.
Uint8List _universal(Uint8List object, {required bool isArm64}) {
  const start = 4096;
  final bytes = Uint8List(start + object.length)..setAll(start, object);
  final words = ByteData.sublistView(bytes);
  for (final (i, word) in [
    ...[0xcafebabe, 2],
    ...[7, 3, 64, 64, 0],
    ...[isArm64 ? 0x0100000c : 0x01000007, isArm64 ? 0 : 3],
    ...[start, object.length, 12],
  ].indexed) {
    words.setUint32(i * 4, word);
  }
  return bytes;
}
