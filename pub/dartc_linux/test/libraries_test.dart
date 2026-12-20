import 'dart:typed_data';

import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:test/test.dart';

void main() {
  for (final machine in ElfMachine.values) {
    test('${machine.name} keeps process symbols and direct imports', () {
      List<String> needed(bool process, {bool math = false}) {
        final code = NativeObject(
          TextSection(Uint8List(4), const {'main': 0}, const []),
          externals: ['dlopen', 'dlsym', 'dlclose', if (math) 'sqrt'],
          alignment: 4,
        );
        return _libraries(
          linkLinuxCommand(
            code,
            machine,
            main: 'main',
            opensProcess: process,
            namesFunctions: false,
          ).bytes,
        );
      }

      expect(needed(false), ['libc.so.6']);
      expect(needed(true), ['libc.so.6', 'libm.so.6']);
      expect(needed(false, math: true), ['libc.so.6', 'libm.so.6']);
    });
  }
}

// Follow SHT_DYNAMIC's string table to each DT_NEEDED entry.
List<String> _libraries(Uint8List bytes) {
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
  return [
    for (var i = base; i < base + u64(table + 32) && u64(i) != 0; i += 16)
      if (u64(i) == 1) name(strings + u64(i + 8)),
  ];
}
