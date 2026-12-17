import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:dartc_object/dartc_object.dart' show Safepoint;
import 'package:test/test.dart';

void main() {
  test('a cold entry still starts a fall-through fragment', () {
    const v = ValueId.new, b = BlockId.new;
    final fn = LirFunction(
      (library: 'example', name: 'store'),
      [
        BasicBlock(
          b(0),
          [v(0), v(1)],
          [(v(2), StoreWord(v(0), v(1), .word))],
          Jump(Edge(b(1))),
          cold: true,
        ),
        BasicBlock(b(1), [], [
          (v(3), StoreWord(v(0), v(1), .word, 8)),
        ], Jump(Edge(b(2)))),
        BasicBlock(b(2), [], [], Return(v(1))),
      ],
    );
    final plan = RegisterAllocation(fn, _bank);
    expect(plan.canFallThrough, isTrue);
    expect(plan.fallThroughOrder(), fn.blocks);
  });

  test(
    'a back edge can reclaim the sum after its last use on this path',
    _lastUse,
  );

  test(
    'a frame orders physical spill distances and preserved bank indices',
    () {
      final points = <Safepoint>[];
      final frame = ManagedFrame(
        points,
        [19, 20, 21],
        {20: 16},
        (i) => 96 - 8 * i,
      );
      frame.safepoint(36, [
        .inSlot(1),
        .inRegister(21),
        .inSlot(0),
        .inRegister(19),
        .inSlot(5),
      ]);
      final point = points.single;
      expect(point.offset, 36);
      expect(point.slots, [56, 88, 96]);
      expect(point.registers, [0, 2]);
      expect(point.saved, {1: 16});
    },
  );

  test('a nested call extends a frame, consecutive calls share space', () {
    const run = (library: 'example', name: 'run');
    const invoke = (library: 'example', name: 'invoke');
    const address = ValueId(0), result = ValueId(1);
    LirFunction fn(Declaration name, List<(ValueId, WordOp)> prefix) =>
        LirFunction(name, [
          BasicBlock(
            const BlockId(0),
            [address],
            [...prefix, (result, CallAddress(address, []))],
            Return(result),
          ),
        ]);
    final a = fn(run, [
      (const ValueId(2), CallDirect(invoke, [address])),
    ]);
    final b = fn(invoke, const []);
    const callback = 48;
    final nested = integerFrameBound(b) + callback;
    final depths = callFrameBounds([a, b], indirectBytes: callback);
    expect(depths[invoke], nested);
    expect(depths[run], integerFrameBound(a) + nested);
  });
}

final _bank = RegisterFile(
  words: [0, 1, 2, 3, 4],
  doubles: [],
  preserved: [2, 3, 4],
  preservedDoubles: [],
  arguments: (args, _) => args.indexed.map((e) => (e.$2, e.$1)),
  result: (_) => 0,
);

void _lastUse() {
  const v = ValueId.new, b = BlockId.new;
  const read = (library: 'example', name: 'read');
  RegisterAllocation plan(bool reuse) {
    final run = LirFunction(
      (library: 'example', name: 'run'),
      [
        BasicBlock(b(0), [v(0)], [], Jump(Edge(b(1), [v(0)]))),
        BasicBlock(b(1), [v(1)], [], Branch(v(1), Edge(b(2)), Edge(b(3)))),
        BasicBlock(b(2), [], [
          (v(2), CallDirect(read, [v(1)])),
          (v(3), AddI64(v(1), v(2))),
          if (reuse) (v(4), AddI64(v(3), v(1))),
        ], Jump(Edge(b(1), [reuse ? v(4) : v(3)]))),
        BasicBlock(b(3), [], [], Return(v(1))),
      ],
    );
    return RegisterAllocation(run, _bank);
  }

  final alone = plan(false), shared = plan(true);
  expect(alone.locations[v(1)], alone.locations[v(3)]);
  expect(shared.locations[v(1)], isNot(shared.locations[v(3)]));
  expect(shared.locations[v(1)], shared.locations[v(4)]);
}
