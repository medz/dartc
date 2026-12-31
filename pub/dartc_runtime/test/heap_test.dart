import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('a single possible owner prevents recycling all array storage', () {
    bool indexed(
      FrameUses? frames, {
      HeapRoots roots = const HeapRoots(),
      bool resources = false,
    }) => HeapPlan(
      [
        HeapLayout(0, [], stride: 1),
        if (resources)
          HeapLayout(
            4,
            [],
            weak: WeakFields.attachment(
              target: 0,
              callback: 1,
              token: 2,
              charge: 3,
            ),
          ),
      ],
      everyAllocation: false,
      frames: frames,
      roots: roots,
    ).indexed;

    expect(indexed(FrameUses()), isFalse);
    expect(indexed(null), isTrue);
    expect(indexed(FrameUses()..include([24], [], {})), isTrue);
    expect(indexed(FrameUses()..include([], [0], {})), isTrue);
    expect(
      indexed(
        FrameUses(),
        roots: const HeapRoots(
          globals: [(symbol: 'roots', first: 0, count: 1)],
        ),
      ),
      isTrue,
    );
    expect(
      indexed(FrameUses(), roots: const HeapRoots(suspended: 'caller')),
      isTrue,
    );
    expect(indexed(FrameUses(), resources: true), isTrue);
  });

  // Else a full heap finds its chunks no room, which collects once more, and so
  // on until the stack ends.
  test('no chunk lies in the upper half of a small heap', () {
    for (final space in [const HeapSpace(), HeapSpace.mobile]) {
      const page = Declaration(library: 'test', name: 'page');
      final services =
          HeapPlan(
            [HeapLayout(0, [], stride: 1)],
            everyAllocation: false,
            large: true,
            space: space,
          ).services(
            (
              map: page,
              mapNew: null,
              end: page,
              status: null,
              anonymous: 0,
              commit: null,
              discard: null,
              large: null,
              release: null,
              watch: null,
            ),
            anchor: 'anchor',
            entries: {allocateObject},
          );
      final arm = services.singleWhere((f) => f.declaration.name == 'arm');
      final shifts = [
        for (final (_, op) in arm.blocks.first.definitions)
          if (op case ShiftRightI64(:final bits)) bits,
      ];
      expect(shifts, contains(space.bits - 1));
    }
  });
}
