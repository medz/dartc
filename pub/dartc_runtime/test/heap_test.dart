import 'package:dartc_ir/mir.dart' show WeakFields;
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
}
