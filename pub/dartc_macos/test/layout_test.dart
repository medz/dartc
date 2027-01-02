import 'dart:typed_data';

import 'package:dartc_macos/dartc_macos.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:test/test.dart';

void main() {
  test('dyld binds consecutive imports in the first data segment', () {
    final text = TextSection(Uint8List(4), const {'entry': 0}, const []);
    for (final library in [false, true]) {
      for (final initialized in [false, true]) {
        final code = NativeObject(
          text,
          externals: const ['malloc', 'free'],
          zeroFill: const {'queue': 8},
          objects: {
            if (initialized)
              'pointer': DataFragment(Uint8List(8), const {
                0: 'entry',
              }, writable: false),
          },
        );
        final image = library
            ? linkMachoLibrary(code, .arm64, name: 'lib', identifier: 'lib')
            : linkMacho(code, .arm64, entry: 'entry', identifier: 'app').bytes;
        final data = ByteData.sublistView(image);
        int field(int at) => data.getUint32(at, .little);
        final commands = <int, int>{};
        final segments = <int>[];
        var at = 32;
        for (var i = 0; i < field(16); i++) {
          if (field(at) == 0x19) segments.add(at); // LC_SEGMENT_64
          commands[field(at)] = at;
          at += field(at + 4);
        }
        // Only executables have __PAGEZERO before __TEXT.
        final index = library ? 1 : 2;
        final got = segments[index];
        expect(
          data.getUint64(got + 48, .little),
          initialized ? MachoMachine.arm64.pageBytes : 0,
        );
        expect(field(got + 68), 0x10); // SG_READ_ONLY
        expect(field(got + 72 + 64), initialized ? 0 : 1); // S_ZEROFILL
        const info = 0x80000022, chains = 0x80000034;
        expect(commands.containsKey(chains), initialized);
        expect(commands.containsKey(info), !initialized);
        if (initialized) continue;
        final bind = field(commands[info]! + 16);
        expect(image.skip(bind).take(22), [
          0x11,
          0x51,
          0x70 | index,
          0,
          0x40,
          ...'_malloc'.codeUnits,
          0,
          0x90,
          0x40,
          ...'_free'.codeUnits,
          0,
          0x90,
        ]);
      }
    }
  });

  test(
    'namesFunctions emits local LC_SYMTAB entries',
    _namesFunctionsEmitsLocalSymtab,
  );
}

void _namesFunctionsEmitsLocalSymtab() {
  final text = TextSection(Uint8List(8), const {
    'entry': 0,
    'helper': 4,
  }, const []);
  for (final namesFunctions in [false, true]) {
    final image = linkMacho(
      NativeObject(text),
      .arm64,
      entry: 'entry',
      identifier: 'syms',
      namesFunctions: namesFunctions,
    ).bytes;
    final data = ByteData.sublistView(image);
    int field(int at) => data.getUint32(at, .little);
    int? symtab;
    var at = 32;
    for (var i = 0; i < field(16); i++) {
      if (field(at) == 0x2) symtab = at; // LC_SYMTAB
      at += field(at + 4);
    }
    expect(symtab, isNotNull);
    final count = field(symtab! + 12);
    if (!namesFunctions) {
      expect(count, 0);
      continue;
    }
    expect(count, 2);
    final symOff = field(symtab + 8);
    final strOff = field(symtab + 16);
    final strSize = field(symtab + 20);
    final strings = String.fromCharCodes(
      Uint8List.sublistView(image, strOff, strOff + strSize),
    );
    final names = <String>[];
    for (var i = 0; i < count; i++) {
      final nameIndex = field(symOff + i * 16);
      final end = strings.indexOf('\x00', nameIndex);
      names.add(strings.substring(nameIndex, end));
    }
    expect(names, containsAll(['entry', 'helper']));
  }
}
