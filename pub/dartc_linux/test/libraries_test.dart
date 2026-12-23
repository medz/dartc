import 'dart:typed_data';

import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:test/test.dart';

void main() {
  for (final machine in ElfMachine.values) {
    test('${machine.name} leaves a self-contained library independent', () {
      final code = NativeObject(
        TextSection(Uint8List(4), const {'f': 0}, const []),
        alignment: 4,
      );
      final library = linkElfLibrary(code, machine, .glibc, name: 'libf.so');
      expect(_dynamic(library).libraries, isEmpty);
    });

    test('${machine.name} loads assets without extra dependencies', () {
      final code = NativeObject(
        TextSection(Uint8List(4), const {'main': 0}, const []),
        externals: [
          'dlopen',
          'dlsym',
          'dlclose',
          'dlerror',
          'readlink',
          'pthread_create',
          '__cxa_atexit',
        ],
        alignment: 4,
      );
      final command = linkLinuxCommand(
        code,
        machine,
        main: 'main',
        namesFunctions: false,
      );
      final library = linkElfLibrary(
        code,
        machine,
        .glibc,
        name: 'libasset.so',
      );
      final program = _dynamic(command.bytes), image = _dynamic(library);
      expect(program.libraries, ['libc.so.6']);
      expect(image.libraries, ['libc.so.6']);
      // DT_FLAGS keeps DF_BIND_NOW and permits $ORIGIN on the command.
      expect(program.flags, 8 | 1);
      expect(image.flags, 8);
    });
  }
}

// Follow SHT_DYNAMIC and its string table to DT_FLAGS and DT_NEEDED.
({List<String> libraries, int flags}) _dynamic(Uint8List bytes) {
  final elf = ByteData.sublistView(bytes);
  int u16(int at) => elf.getUint16(at, .little);
  int u32(int at) => elf.getUint32(at, .little);
  int u64(int at) => elf.getUint64(at, .little);
  int section(int i) => u64(40) + i * u16(58);
  final table = [
    for (var i = 1; i < u16(60); i++)
      if (u32(section(i) + 4) == 6) section(i),
  ].single;
  final strings = u64(section(u32(table + 40)) + 24);
  String name(int start) =>
      String.fromCharCodes(bytes, start, bytes.indexOf(0, start));
  final base = u64(table + 24);
  final libraries = <String>[];
  int? flags;
  for (var i = base; i < base + u64(table + 32) && u64(i) != 0; i += 16) {
    if (u64(i) == 1) libraries.add(name(strings + u64(i + 8)));
    if (u64(i) == 30) flags = u64(i + 8);
  }
  return (libraries: libraries, flags: flags!);
}
