import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:test/test.dart';

void main() {
  test('complete functions can fill a block without shifting later code', () {
    Fragment leaf(String name, int size) =>
        Fragment(name, Uint8List(size), const []);
    final caller = Fragment.assembled(
      'caller',
      TextSection(
        Uint8List.fromList([0xe8, 0, 0, 0, 0, 0xc3]),
        const {},
        [Relocation(1, .call32, 'after')],
        [Safepoint(5, const [])],
      ),
    );
    final functions = [
      leaf('start', 6),
      caller,
      leaf('fit', 10),
      leaf('after', 1),
    ];
    ElfMachine.x64.packFunctions(functions);
    final text = TextSection.assemble(functions);
    expect(text.symbols, {'start': 0, 'fit': 6, 'caller': 16, 'after': 22});
    expect(text.bytes.length, 23);
    expect(text.relocations.single.offset, 17);
    expect(text.safepoints.single.offset, 21);
  });

  for (final (machine, number, instruction, at, kind, type, addend) in [
    (ElfMachine.arm64, 183, [0, 0, 0, 0x94], 0, RelocationKind.call26, 283, 0),
    (ElfMachine.x64, 62, [0xe8, 0, 0, 0, 0], 1, RelocationKind.call32, 4, -4),
  ]) {
    test('ELF ${machine.name} external call without any data sections', () {
      final code = NativeObject(
        TextSection(
          Uint8List.fromList(instruction),
          const {'body': 0},
          [Relocation(at, kind, 'callee')],
        ),
        alignment: 4,
        exports: const {'caller': 'body'},
        externals: const ['callee'],
      );
      final bytes = writeElfObject(code, machine);
      final elf = ByteData.sublistView(bytes);
      int u16(int p) => elf.getUint16(p, .little);
      int u32(int p) => elf.getUint32(p, .little);
      int u64(int p) => elf.getUint64(p, .little);
      int header(int index) => u64(40) + u16(58) * index;
      expect(u16(18), number);

      // The host linker can place the section at a fetch boundary
      // without any padding between the instructions in this object.
      final text = header(1);
      expect(u64(text + 48), machine == .x64 ? 16 : 4);
      expect(u64(text + 32), instruction.length);

      // Follow SHT_RELA's links to the symbol and its name.
      final rela = [
        for (var i = 1; i < u16(60); i++)
          if (u32(header(i) + 4) == 4) header(i),
      ].single;
      final ref = u64(rela + 24);
      expect(
        (u64(ref), u32(ref + 8), elf.getInt64(ref + 16, .little)),
        (at, type, addend),
      );
      final symbols = header(u32(rela + 40));
      final symbol = u64(symbols + 24) + u32(ref + 12) * u64(symbols + 56);
      final names = header(u32(symbols + 40));
      final name = u64(names + 24) + u32(symbol);
      expect(u16(symbol + 6), 0);
      expect(
        String.fromCharCodes(bytes, name, bytes.indexOf(0, name)),
        'callee',
      );
    });
  }
}
