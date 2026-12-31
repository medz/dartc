import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';
import 'package:test/test.dart';

void main() {
  test('a function that is packed and read again is the same', _again);
}

void _again() {
  const steps = [
    PushStep(1, 5),
    AllocateStep(4, 1 << 20),
    VectorStep(8, 6, 16),
    SaveStep(12, 19, second: 20, offset: 8, moved: 32),
    SaveStep(16, 21),
    RecordStep(20, 16),
    TouchStep(24),
  ];
  final code = Uint8List.fromList(List.generate(300, (i) => i & 0xff));
  final before = Fragment.assembled(
    'grow',
    TextSection(
      code,
      const {},
      [
        Relocation(4, .call26, 'allocate'),
        Relocation(200, .relative32, 'heap', -4),
        Relocation(296, .call32, 'allocate', 1 << 40),
      ],
      const [
        Safepoint(8, [-16, 300], registers: [1, 3], saved: {1: 8, 3: -24}),
        Safepoint(204, []),
      ],
    ),
    loops: const [(10, 40), (128, 190)],
    exit: (5, 16),
    frames: const [CodeFrame(0, 300, steps)],
  );
  final after = Fragment.unpack(before.packed);
  expect(after.packed, before.packed);
  expect((after.symbol, after.exit), ('grow', (5, 16)));
  expect(after.code, code);
  expect(after.loops, before.loops);
  expect(
    [for (final r in after.relocations) (r.offset, r.kind, r.symbol, r.addend)],
    [
      (4, RelocationKind.call26, 'allocate', 0),
      (200, RelocationKind.relative32, 'heap', -4),
      (296, RelocationKind.call32, 'allocate', 1 << 40),
    ],
  );
  final [first, second] = after.safepoints;
  expect((first.offset, second.offset), (8, 204));
  expect(first.slots, [-16, 300]);
  expect(first.registers, [1, 3]);
  expect(first.saved, {1: 8, 3: -24});
  expect([...second.slots, ...second.registers], isEmpty);
  final CodeFrame(:end, steps: read) = after.frames.single;
  expect((end, read.length), (300, steps.length));
  final SaveStep(second: pair, :offset, :moved) = read[3] as SaveStep;
  expect((pair, offset, moved), (20, 8, 32));
  expect((read[4] as SaveStep).second, isNull);

  // A program decides what a name stands for.
  final named = Fragment.unpack(before.packed, (name) => 'own.$name');
  expect(named.symbol, 'own.grow');
  expect(named.relocations.first.symbol, 'own.allocate');
}
