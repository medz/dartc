import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:test/test.dart';

void main() {
  test('ELF binds only in-range references within text', _sameSection);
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

  test('ARM64 exchanges whole blocks to contain a short entry', _splitEntry);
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

void _splitEntry() {
  Fragment body(String name, int n) => Fragment(name, Uint8List(n), const []);
  final caller = Fragment.assembled(
    'small',
    TextSection(
      Uint8List(28),
      const {},
      [Relocation(4, .call26, 'start')],
      [Safepoint(8, const [])],
    ),
  );
  List<Fragment> group(int bytes) => [
    body('start', 28),
    caller,
    body('middle', 12),
    body('other', bytes),
  ];
  final functions = group(60);
  ElfMachine.arm64.packFunctions(functions);
  final text = TextSection.assemble(functions);
  expect(text.symbols, {'start': 0, 'other': 28, 'middle': 88, 'small': 100});
  expect(text.bytes.length, 128);
  expect(text.relocations.single.offset, 104);
  expect(text.safepoints.single.offset, 108);

  // A different remainder would move the middle of the group within
  // its block. Leave these functions alone.
  final near = group(56);
  ElfMachine.arm64.packFunctions(near);
  expect(near[1], same(caller));
}

void _sameSection() {
  for (final machine in ElfMachine.values) {
    final arm = machine == .arm64;
    final original = Uint8List.fromList(
      arm
          ? [0, 0, 0, 0x94, 0, 0, 0, 0x14, 0, 0, 0, 0x94]
          : [0xe8, 0, 0, 0, 0, 0x83, 0x3d, 0, 0, 0, 0, 0, 0xe9, 0, 0, 0, 0],
    );
    final code = NativeObject(
      TextSection(
        original.asUnmodifiableView(),
        const {'start': 0},
        [
          if (arm) ...[
            Relocation(0, .call26, 'start', 8),
            Relocation(4, .call26, 'start'),
            Relocation(8, .call26, 'start', (1 << 27) + 8),
          ] else ...[
            Relocation(1, .call32, 'start', 12),
            // The compare also has a trailing byte after its displacement.
            Relocation(7, .relative32, 'start', -1),
            Relocation(13, .call32, 'start', (1 << 31) + 17),
          ],
        ],
      ),
    );
    final elf = ByteData.sublistView(writeElfObject(code, machine));
    int word(int p) => elf.getUint32(p, .little);
    int wide(int p) => elf.getUint64(p, .little);
    final stride = elf.getUint16(58, .little);
    final text = wide(40) + stride, data = wide(text + 24);
    if (arm) {
      expect(word(data), 0x94000002);
      expect(word(data + 4), 0x17ffffff);
    } else {
      expect(word(data + 1), 7);
      expect(elf.getInt32(data + 7, .little), -12);
    }
    final rela = text + stride;
    expect(word(rela + 4), 4);
    expect(wide(rela + 32), 24);
    final entry = wide(rela + 24);
    expect(wide(entry), arm ? 8 : 13);
    expect(wide(entry + 16), arm ? (1 << 27) + 8 : (1 << 31) + 13);
  }
}
