import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:test/test.dart';

import 'support/bank.dart';

/// Where the blocks of a function stand, so that what runs often falls through.
void main() {
  test('a trip of an inner loop takes one branch', _innerTest);
  test('an outer test follows the inner one', _bothTests);
  test('a loop ends where only rare work leads back', _rareWayBack);
  test('a short rare way stands near only outside of loops', _nearDetour);
  test('the way that reads falls through past those that compute', _arms);
  test('a trip that reads takes no jump over the moves of others', _skips);
  test('a trip of a search takes one branch', _wayBack);
  test('the way out of a loop stands behind it', _wayOut);
  test('the way out of an inner loop stands behind it', _wayOutward);
  test('conditional edges share their moves behind one of them', _sharedWays);
}

/// The way out of the inner loop leads on in the outer one. It comes along
/// when the test moves behind the block that jumps back to it.
void _innerTest() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'rounds'), [
    BasicBlock(b(0), [v(0)], const [], Jump(Edge(b(1), [v(0)]))),
    BasicBlock(b(1), [v(1)], [(v(2), ConstI64(1))], Jump(Edge(b(2), [v(0)]))),
    BasicBlock(b(2), [v(3)], [], Branch(v(3), Edge(b(4)), Edge(b(3)))),
    BasicBlock(b(3), [], [
      (v(5), SubI64(v(1), v(2))),
    ], Branch(v(5), Edge(b(1), [v(5)]), Edge(b(5)))),
    BasicBlock(b(4), [], [
      (v(4), SubI64(v(3), v(2))),
    ], Jump(Edge(b(2), [v(4)]))),
    BasicBlock(b(5), [], [], Return(v(0))),
  ]);
  final order = RegisterAllocation(f, bank).layout();
  expect(order.map((block) => block.id.index), [0, 1, 4, 2, 3, 5]);
}

/// The inner loop leaves for the test of the outer one.
void _bothTests() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'nested'), [
    BasicBlock(b(0), [v(0)], [(v(1), ConstI64(1))], Jump(Edge(b(1), [v(0)]))),
    BasicBlock(b(1), [v(2)], [], Branch(v(2), Edge(b(2)), Edge(b(5)))),
    BasicBlock(b(2), [], [
      (v(3), SubI64(v(2), v(1))),
    ], Jump(Edge(b(3), [v(0)]))),
    BasicBlock(b(3), [v(4)], [], Branch(v(4), Edge(b(4)), Edge(b(1), [v(3)]))),
    BasicBlock(b(4), [], [
      (v(5), SubI64(v(4), v(1))),
    ], Jump(Edge(b(3), [v(5)]))),
    BasicBlock(b(5), [], [], Return(v(0))),
  ]);
  final order = RegisterAllocation(f, bank).layout();
  final ids = [
    for (final block in order)
      if (block.id.index < 6) block.id.index,
  ];
  expect(ids, [0, 2, 4, 3, 1, 5]);
}

/// The way out of the inner loop comes back only through a cold block.
void _rareWayBack() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'rare'), [
    BasicBlock(b(0), [v(0)], [(v(1), ConstI64(1))], Jump(Edge(b(1), [v(0)]))),
    BasicBlock(b(1), [v(2)], [], Branch(v(2), Edge(b(2)), Edge(b(6)))),
    BasicBlock(b(2), [], [
      (v(3), SubI64(v(2), v(1))),
    ], Jump(Edge(b(3), [v(0)]))),
    BasicBlock(b(3), [v(4)], [], Branch(v(4), Edge(b(5)), Edge(b(4)))),
    BasicBlock(b(4), [], [], Branch(v(3), Edge(b(1), [v(3)]), Edge(b(7)))),
    BasicBlock(b(5), [], [
      (v(5), SubI64(v(4), v(1))),
    ], Jump(Edge(b(3), [v(5)]))),
    BasicBlock(b(6), [], [], Return(v(0))),
    BasicBlock(
      b(7),
      [],
      [(v(6), StoreWord(v(4), v(0), .word))],
      Jump(Edge(b(5))),
      cold: true,
    ),
  ]);
  final order = RegisterAllocation(f, bank).layout();
  final ids = [
    for (final block in order)
      if (block.id.index < 6) block.id.index,
  ];
  expect(ids, [0, 1, 2, 5, 3, 4]);
}

/// A rare block comes back to the usual way, in a loop or before a return.
void _nearDetour() {
  const v = ValueId.new, b = BlockId.new;
  List<int> order({required bool loops, required bool nearer}) {
    final f = LirFunction(Declaration(library: 'test', name: 'near'), [
      BasicBlock(b(0), [v(0)], [], Jump(Edge(b(1)))),
      BasicBlock(b(1), [], [
        (v(1), LoadWord(v(0), .word)),
      ], Branch(v(1), Edge(b(4)), Edge(b(2)))),
      BasicBlock(
        b(2),
        [],
        [],
        loops
            ? Branch(v(0), Edge(b(1)), Edge(b(3)))
            : Branch(v(0), Edge(b(3)), Edge(b(5))),
      ),
      BasicBlock(b(3), [], [], Return(v(0))),
      BasicBlock(
        b(4),
        [],
        [(v(2), StoreWord(v(0), v(0), .word))],
        Jump(Edge(b(2))),
        cold: true,
      ),
      if (!loops) BasicBlock(b(5), [], [], Return(v(1))),
    ]);
    final blocks = RegisterAllocation(f, bank).layout(nearer: nearer);
    return [for (final block in blocks) block.id.index];
  }

  expect(order(loops: false, nearer: true), containsAllInOrder([1, 4, 2]));
  expect(order(loops: false, nearer: false).last, 4);
  expect(order(loops: true, nearer: true).last, 4);
}

/// One way reads the class of an object and another one counts, before both
/// lead to a test.
void _arms() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'arms'), [
    BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(1)), Edge(b(2)))),
    BasicBlock(b(1), [], [
      (v(1), LoadWord(v(0), .word)),
    ], Jump(Edge(b(3), [v(1)]))),
    BasicBlock(b(2), [], [
      (v(2), AddI64(v(0), v(0))),
    ], Jump(Edge(b(3), [v(2)]))),
    BasicBlock(b(3), [v(3)], [], Return(v(3))),
  ]);
  final order = RegisterAllocation(f, bank).layout();
  expect(order.map((block) => block.id.index), [0, 1, 3, 2]);
}

/// A trip reads a word, or skips that and takes the same value as the others.
void _skips() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'skips'), [
    BasicBlock(b(0), [v(0)], [(v(1), ConstI64(1))], Jump(Edge(b(3), [v(0)]))),
    BasicBlock(
      b(3),
      [v(4)],
      [(v(5), SubI64(v(4), v(1)))],
      Branch(v(5), Edge(b(1)), Edge(b(4))),
    ),
    BasicBlock(b(1), [], [
      (v(2), SubI64(v(5), v(1))),
    ], Branch(v(2), Edge(b(2)), Edge(b(5), [v(0)]))),
    BasicBlock(b(2), [], [
      (v(3), LoadWord(v(2), .word)),
    ], Jump(Edge(b(5), [v(3)]))),
    BasicBlock(
      b(5),
      [v(6)],
      [(v(7), SubI64(v(6), v(1)))],
      Branch(v(7), Edge(b(6)), Edge(b(4))),
    ),
    BasicBlock(b(6), [], [
      (v(8), StoreWord(v(7), v(0), .word)),
    ], Jump(Edge(b(3), [v(7)]))),
    BasicBlock(b(4), [], [], Return(v(0))),
  ]);
  final order = RegisterAllocation(f, bank).layout();
  final at = order.indexWhere((block) => block.id == b(1));
  final trip = order.skip(at).take(3).map((block) => block.id.index);
  expect(trip, [1, 2, 5]);
  final skip = (order[at].end as Branch).no;
  final aside = order.singleWhere((block) => block.id == skip.block);
  expect(aside.end.edges.single.arguments, [v(0)]);
}

/// The way into a loop reads the length of a list, and the way back counts.
void _wayBack() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'search'), [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(3), ConstI64(1))],
      Branch(v(1), Edge(b(5)), Edge(b(4))),
    ),
    BasicBlock(b(5), [], [
      (v(2), LoadWord(v(0), .word)),
    ], Jump(Edge(b(1), [v(1)]))),
    BasicBlock(
      b(1),
      [v(4)],
      [(v(5), SignedLessI64(v(4), v(2)))],
      Branch(v(5), Edge(b(2)), Edge(b(4))),
    ),
    BasicBlock(b(2), [], [
      (v(6), LoadWord(v(4), .word)),
      (v(7), EqualI64(v(6), v(1))),
      (v(8), AddI64(v(4), v(3))),
    ], Branch(v(7), Edge(b(3)), Edge(b(1), [v(8)]))),
    BasicBlock(b(3), [], [], Return(v(4))),
    BasicBlock(b(4), [], [], Return(v(3))),
  ]);
  final order = RegisterAllocation(f, bank).layout();
  expect(order.map((block) => block.id.index).skip(3), [1, 2, 3, 4]);
}

/// A search ends in the middle of a trip, which goes on straight ahead.
void _wayOut() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'search'), [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), ConstI64(8))],
      Jump(Edge(b(1), [v(0)])),
    ),
    BasicBlock(
      b(1),
      [v(3)],
      [(v(4), LoadWord(v(3), .word)), (v(5), EqualI64(v(4), v(1)))],
      Branch(v(5), Edge(b(2)), Edge(b(3))),
    ),
    BasicBlock(b(2), [], [], Return(v(3))),
    BasicBlock(b(3), [], [
      (v(6), AddI64(v(3), v(2))),
      (v(7), LoadWord(v(6), .word)),
    ], Branch(v(7), Edge(b(1), [v(6)]), Edge(b(4)))),
    BasicBlock(b(4), [], [], Return(v(2))),
  ]);
  final order = RegisterAllocation(f, bank).layout();
  expect(order.map((block) => block.id.index).take(3), [0, 1, 3]);
}

/// The search starts anew where it ends.
void _wayOutward() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'searches'), [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), ConstI64(8))],
      Jump(Edge(b(5), [v(0)])),
    ),
    BasicBlock(
      b(5),
      [v(8)],
      [(v(9), LoadWord(v(8), .word))],
      Jump(Edge(b(1), [v(9)])),
    ),
    BasicBlock(
      b(1),
      [v(3)],
      [(v(4), LoadWord(v(3), .word)), (v(5), EqualI64(v(4), v(1)))],
      Branch(v(5), Edge(b(2)), Edge(b(3))),
    ),
    BasicBlock(b(2), [], [
      (v(10), AddI64(v(3), v(1))),
      (v(11), LoadWord(v(10), .word)),
    ], Branch(v(11), Edge(b(5), [v(11)]), Edge(b(4)))),
    BasicBlock(b(3), [], [
      (v(6), AddI64(v(3), v(2))),
      (v(7), LoadWord(v(6), .word)),
    ], Branch(v(7), Edge(b(1), [v(6)]), Edge(b(4)))),
    BasicBlock(b(4), [], [], Return(v(2))),
  ]);
  final order = RegisterAllocation(f, bank).layout();
  final ids = order.map((block) => block.id.index).toList();
  expect(ids[ids.indexOf(1) + 1], 3);
}

/// Two tests leave with the same constant, and what falls through has another.
void _sharedWays() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'ways'), [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), ConstI64(7)), (v(3), ConstI64(9))],
      Branch(v(0), Edge(b(3), [v(2)]), Edge(b(1))),
    ),
    BasicBlock(b(1), [], [
      (v(4), StoreWord(v(1), v(0), .word)),
    ], Branch(v(1), Edge(b(3), [v(2)]), Edge(b(2)))),
    BasicBlock(b(2), [], [
      (v(5), StoreWord(v(1), v(1), .word)),
    ], Jump(Edge(b(3), [v(3)]))),
    BasicBlock(b(3), [v(6)], [], Return(v(6))),
  ]);
  final order = RegisterAllocation(f, bank).layout();
  final [first, moves, second, last, _] = order;
  expect([first, second, last].map((block) => block.id), [b(0), b(1), b(2)]);
  expect(moves.definitions, isEmpty);
  expect(moves.end.edges.single.arguments, [v(2)]);
  for (final block in [first, second]) {
    expect(block.end.edges.map((e) => e.block), contains(moves.id));
  }
}
