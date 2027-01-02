import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

const PageServices _pages = (
  map: Declaration(library: 'libc', name: 'mmap'),
  mapNew: null,
  end: Declaration(library: 'libc', name: 'exit'),
  status: 1,
  anonymous: 0x1002,
  unsaved: null,
  commit: null,
  discard: null,
  large: null,
  watch: null,
  release: null,
);

void main() {
  test('a single possible owner prevents recycling all array storage', _owner);
  test('HeapPlan emits cloneObject only when requested', _cloneService);
}

void _owner() {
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
      roots: const HeapRoots(globals: [(symbol: 'roots', first: 0, count: 1)]),
    ),
    isTrue,
  );
  expect(
    indexed(FrameUses(), roots: const HeapRoots(suspended: 'caller')),
    isTrue,
  );
  expect(indexed(FrameUses(), resources: true), isTrue);
}

void _cloneService() {
  final fixed = HeapPlan([
    HeapLayout(2, [0]),
  ], everyAllocation: false);
  final without = fixed.services(
    _pages,
    anchor: 'anchor',
    entries: {allocateObject},
  );
  expect(without.any((f) => f.declaration == cloneObject), isFalse);

  for (final layouts in [
    [
      HeapLayout(2, [0]),
    ],
    [HeapLayout(0, []), HeapLayout(0, [], stride: 1)],
  ]) {
    final plan = HeapPlan(layouts, everyAllocation: false);
    final services = plan.services(
      _pages,
      anchor: 'anchor',
      entries: {allocateObject, cloneObject},
    );
    final clone = services.singleWhere((f) => f.declaration == cloneObject);
    expect(clone.signature.references, {0});
    expect(clone.signature.returnsReference, isTrue);

    final ops = clone.blocks.expand((b) => b.definitions).map((d) => d.$2);
    final allocCall = ops.whereType<CallDirect>().single;
    expect(allocCall.target, allocateObject);
    expect(allocCall.collects, isTrue);
    final consts = ops.whereType<ConstI64>().map((c) => c.bits);
    expect(consts, contains(heapFormat.offsetOf(0)));
  }
}
