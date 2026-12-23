import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:dartc_object/dartc_object.dart' show Safepoint;
import 'package:test/test.dart';

void main() {
  test('only a cold call stores and loads what it changes', _coldCall);
  test('the store of a parameter takes the space of a frame', _arrival);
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

  test('collecting calls reuse the same spill slots', _pressure);
}

final _bank = RegisterFile(
  words: [0, 1, 2, 3, 4],
  doubles: [],
  preserved: [2, 3, 4],
  preservedDoubles: [],
  bank: const [],
  wordArguments: [0, 1, 2, 3, 4],
  floatingArguments: [],
  resultArea: 4,
  context: 1,
  wordResults: [0],
  floatingResults: [],
);

/// A loop that calls in a cold block. Its parameters are the count and a
/// word that the loop adds.
void _coldCall() {
  const v = ValueId.new, b = BlockId.new;
  const refill = Declaration(library: 'example', name: 'refill');
  RegisterAllocation plan({bool cold = true, int? changes}) =>
      RegisterAllocation(
        LirFunction(Declaration(library: 'example', name: 'run'), [
          BasicBlock(b(0), [v(0), v(1)], [], Jump(Edge(b(1), [v(0)]))),
          BasicBlock(
            b(1),
            [v(2)],
            [(v(3), AddI64(v(2), v(1)))],
            Branch(v(3), Edge(b(2)), Edge(b(3))),
          ),
          BasicBlock(
            b(2),
            [],
            [(v(4), CallDirect(refill, [], signature: .new(changes: changes)))],
            Jump(Edge(b(1), [v(3)])),
            cold: cold,
          ),
          BasicBlock(b(3), [], [], Return(v(3))),
        ]),
        _bank,
      );

  final aside = plan();
  expect(aside.saved, isEmpty);
  expect(aside.shelve(v(4)).map((m) => m.from), {
    aside.locations[v(1)],
    aside.locations[v(3)],
  });
  expect(aside.unshelve(v(4)).map((m) => (m.from, m.to)), [
    for (final (:from, bits: _, :to, wide: _) in aside.shelve(v(4))) (to, from),
  ]);

  // The frame stands only around the call.
  expect(aside.framedCalls, {v(4)});

  final hot = plan(cold: false);
  expect(hot.framedCalls, isEmpty);
  expect(hot.saved, hasLength(2));
  expect(hot.shelve(v(4)), isEmpty);

  // The callee leaves all but its first register alone.
  final quiet = plan(changes: 1);
  expect(quiet.saved.length + quiet.shelve(v(4)).length, 1);
}

/// A function that passes its parameter on to itself or to one of two cold
/// calls, which it reads afterwards.
void _arrival() {
  const v = ValueId.new, b = BlockId.new;
  const run = Declaration(library: 'example', name: 'run');
  const make = Declaration(library: 'example', name: 'make');
  RegisterAllocation plan({required bool storesMakeFrames}) =>
      RegisterAllocation(
        LirFunction(run, [
          BasicBlock(
            b(0),
            [v(0), v(1)],
            [],
            Branch(v(1), Edge(b(1)), Edge(b(2))),
          ),
          BasicBlock(b(1), [], [
            (v(2), CallDirect(run, [v(0), v(1)])),
            (v(3), AddI64(v(2), v(2))),
          ], Return(v(3))),
          BasicBlock(b(2), [], [], Branch(v(0), Edge(b(3)), Edge(b(4)))),
          for (final i in [3, 4])
            BasicBlock(
              b(i),
              [],
              [
                (v(2 * i), CallDirect(make, [])),
                (v(2 * i + 1), AddI64(v(2 * i), v(0))),
              ],
              Return(v(2 * i + 1)),
              cold: true,
            ),
        ]),
        _bank,
        storesMakeFrames: storesMakeFrames,
      );

  final stored = plan(storesMakeFrames: true);
  expect(stored.saved, isEmpty);
  expect(stored.entering, v(0));
  for (final call in [v(6), v(8)]) {
    expect(stored.shelve(call), isEmpty);
    expect(stored.unshelve(call).single.to, stored.incoming.first);
  }

  final moved = plan(storesMakeFrames: false);
  expect(moved.entering, isNull);
  expect(moved.saved, hasLength(1));
}

void _lastUse() {
  const v = ValueId.new, b = BlockId.new;
  const read = Declaration(library: 'example', name: 'read');
  RegisterAllocation plan(bool reuse) {
    final run = LirFunction(Declaration(library: 'example', name: 'run'), [
      BasicBlock(b(0), [v(0)], [], Jump(Edge(b(1), [v(0)]))),
      BasicBlock(b(1), [v(1)], [], Branch(v(1), Edge(b(2)), Edge(b(3)))),
      BasicBlock(b(2), [], [
        (v(2), CallDirect(read, [v(1)])),
        (v(3), AddI64(v(1), v(2))),
        if (reuse) (v(4), AddI64(v(3), v(1))),
      ], Jump(Edge(b(1), [reuse ? v(4) : v(3)]))),
      BasicBlock(b(3), [], [], Return(v(1))),
    ]);
    return RegisterAllocation(run, _bank);
  }

  final alone = plan(false), shared = plan(true);
  expect(alone.locations[v(1)], alone.locations[v(3)]);
  expect(shared.locations[v(1)], isNot(shared.locations[v(3)]));
  expect(shared.locations[v(1)], shared.locations[v(4)]);
}

void _pressure() {
  const collect = Declaration(library: 'example', name: 'collect');
  const v = ValueId.new, b = BlockId.new;
  final definitions = <(ValueId, WordOp)>[];
  ValueId emit(WordOp op) {
    final id = v(definitions.length + 1);
    definitions.add((id, op));
    return id;
  }

  final area = emit(StackSpace(73));
  final zero = emit(ConstI64(0));
  for (var i = 0; i < 8; i++) {
    final batch = [
      for (var j = 0; j < 9; j++) emit(LoadWord(v(0), .word, j * 8)),
    ];
    final sign = emit(SignedLessI64(batch.first, zero));
    var sum = emit(CallDirect(collect, [area], collects: true, capture: null));
    for (final value in batch.skip(1)) {
      sum = emit(AddI64(sum, value));
    }
    final selected = emit(SelectI64(sign, sum, zero));
    emit(StoreWord(area, selected, .word, i * 8));
  }
  final result = v(definitions.length + 1);
  final body = LirFunction(Declaration(library: 'example', name: 'sum'), [
    BasicBlock(b(0), [v(0)], definitions, Jump(Edge(b(1)))),
    BasicBlock(b(1), [], [(result, LoadWord(area, .word))], Return(result)),
  ]);
  final plan = RegisterAllocation(body, _bank);
  expect(plan.slots, greaterThan(0));
  expect(plan.slots, lessThan(16));
}
