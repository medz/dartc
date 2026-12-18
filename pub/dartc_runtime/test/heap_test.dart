import 'package:dartc_ir/lir.dart' show InitializeWord;
import 'package:dartc_ir/mir.dart' show resourceFields;
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('a shared claim clears every field left to the allocator', () {
    HeapPlan plan(bool stress) => HeapPlan([
      HeapLayout(2, [1]),
    ], everyAllocation: stress);
    final heap = plan(false);
    List<int> cleared(int end) => [
      for (final block in heap.claim(24, end)!.blocks)
        for (final (_, op) in block.definitions)
          if (op is InitializeWord) op.offset,
    ];
    expect(cleared(8), [8, 16]);
    expect(cleared(16), [16]);
    expect(cleared(24), isEmpty);
    expect(plan(true).claim(24, 24), isNull);
  });

  test('a single possible owner prevents recycling all array storage', () {
    bool indexed(
      FrameUses? frames, {
      HeapRoots roots = const HeapRoots(),
      bool resources = false,
    }) => HeapPlan(
      [
        HeapLayout(0, [], stride: 1),
        if (resources) HeapLayout(6, [], weak: resourceFields),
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
      indexed(FrameUses(), roots: const HeapRoots(globals: 'roots', count: 1)),
      isTrue,
    );
    expect(
      indexed(FrameUses(), roots: const HeapRoots(suspended: 'caller')),
      isTrue,
    );
    expect(indexed(FrameUses(), resources: true), isTrue);
  });
}
