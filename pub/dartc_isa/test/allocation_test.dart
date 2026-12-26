import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:dartc_isa/moves.dart';
import 'package:test/test.dart';

import 'support/bank.dart';

void main() {
  test('the selected load falls through to the loop test', _selectedLoad);
  _floatingTests();
  test('a call borrows a register only on a disjoint arm', _disjoint);
  test(
    'a suspended frame owns its roots without saving the entire bank',
    _suspended,
  );
  test('a counted native call falls through to its next test', _nativeLoop);
  test('a trip of an inner loop takes one branch', _innerTest);
  test('an outer test follows the inner one', _bothTests);
  test('a loop ends where only rare work leads back', _rareWayBack);
  test('a short rare way stands near only outside of loops', _nearDetour);
  test('the way that reads falls through past those that compute', _arms);
  test('a trip of a search takes one branch', _wayBack);
  test('edges share the moves that they have in common', _sharedMoves);
  test('a move of lanes waits for each word that it overwrites', _laneMoves);
  test('the moves of a walk fall into its next test', _walkToLast);
  test('the updated arm reuses a loop value kept across a call', _loopJoin);

  test(
    'a loop value takes the saved register its exit keeps across a call',
    () {
      const v = ValueId.new, b = BlockId.new;
      const read = Declaration(library: 'example', name: 'read');
      final plan = RegisterAllocation(
        LirFunction(Declaration(library: 'example', name: 'run'), [
          // The address lives across a call, so a preserved register is
          // saved. The loop starts from a constant, which has no register.
          BasicBlock(
            b(0),
            [v(0)],
            [
              (v(1), CallDirect(read, [])),
              (v(8), StoreWord(v(0), v(1), .word)),
              (v(2), ConstI64(0)),
            ],
            Jump(Edge(b(1), [v(2)])),
          ),
          BasicBlock(b(1), [v(3)], [], Branch(v(3), Edge(b(2)), Edge(b(3)))),
          BasicBlock(b(2), [], [
            (v(4), AddI64(v(3), v(3))),
          ], Jump(Edge(b(1), [v(4)]))),
          BasicBlock(b(3), [], [], Jump(Edge(b(4), [v(3)]))),
          // What the loop leaves with lives across another call.
          BasicBlock(
            b(4),
            [v(5)],
            [(v(6), CallDirect(read, [])), (v(7), AddI64(v(5), v(6)))],
            Return(v(7)),
          ),
        ]),
        bank,
      );
      expect(plan.locations[v(3)], plan.locations[v(5)]);
      expect(plan.saved, hasLength(1));
    },
  );

  test('a value leaves its register to a later one', _exchange);
  test('the address of the isolate stays in its register', _isolate);
}

/// The result is in another register than the isolate, which nothing copies
/// there but the return.
void _isolate() {
  const address = ValueId(0);
  final end = Return(address);
  final plan = RegisterAllocation(
    LirFunction(Declaration(library: 'example', name: 'run'), [
      BasicBlock(const BlockId(0), [], [(address, DataAddress('words'))], end),
    ]),
    bank,
    isolated: {'words': 0},
    isolate: 7,
  );
  expect(plan.locations[address], const Location.inRegister(7));
  expect(plan.returnMoves(end).single.to, const Location.inRegister(0));
}

/// The parameter arrives where the call takes the product.
void _exchange() {
  const v = ValueId.new;
  const next = Declaration(library: 'example', name: 'next');
  final plan = RegisterAllocation(
    LirFunction(Declaration(library: 'example', name: 'run'), [
      BasicBlock(
        const BlockId(0),
        [v(0)],
        [
          (v(1), MulI64(v(0), v(0))),
          (v(2), CallDirect(next, [v(1), v(0)])),
        ],
        Return(v(2)),
      ),
    ]),
    bank,
  );
  final moves = [
    ...plan.entryMoves,
    ...plan.argumentMoves([v(1), v(0)], const CallSignature()),
  ];
  expect(moves.where((m) => m.from != m.to), hasLength(1));
}

void _suspended() {
  const v = ValueId.new;
  const suspend = Declaration(library: 'example', name: 'suspend');
  final plan = RegisterAllocation(
    LirFunction(Declaration(library: 'example', name: 'outer'), [
      BasicBlock(
        const BlockId(0),
        [v(0)],
        [
          (v(1), CallDirect(suspend, [], collects: true)),
          (v(2), CallAddress(v(1), [])),
        ],
        Return(v(0)),
      ),
    ], signature: const CallSignature(references: {0}, returnsReference: true)),
    bank,
    frameRoots: true,
  );
  expect(plan.saved, isEmpty);
  expect(plan.safepoints[v(1)]!.single.isRegister, isFalse);
}

void _loopJoin() {
  const v = ValueId.new, b = BlockId.new;
  const notify = Declaration(library: 'example', name: 'notify');
  final f = LirFunction(Declaration(library: 'test', name: 'sum'), [
    BasicBlock(b(0), [v(0)], [(v(1), ConstI64(0))], Jump(Edge(b(1), [v(1)]))),
    BasicBlock(
      b(1),
      [v(2)],
      [(v(3), LoadWord(v(0), .word))],
      Branch(v(3), Edge(b(3)), Edge(b(2))),
    ),
    BasicBlock(b(2), [], [
      (v(4), CallDirect(notify, [])),
    ], Jump(Edge(b(4), [v(2)]))),
    BasicBlock(b(3), [], [
      (v(5), AddI64(v(2), v(3))),
    ], Jump(Edge(b(4), [v(5)]))),
    BasicBlock(
      b(4),
      [v(6)],
      [(v(7), LoadWord(v(0), .word, 8))],
      Branch(v(7), Edge(b(1), [v(6)]), Edge(b(5))),
    ),
    BasicBlock(b(5), [], [(v(8), StoreWord(v(0), v(6), .word))], Return(v(7))),
  ]);
  final locations = RegisterAllocation(f, bank).locations;
  expect(locations[v(2)]!.isRegister, isTrue);
  expect(locations[v(5)], locations[v(2)]);
  expect(locations[v(6)], locations[v(2)]);
}

void _selectedLoad() {
  const b = BlockId.new, v = ValueId.new;
  final fn = LirFunction(Declaration(library: 'example', name: 'load'), [
    BasicBlock(
      b(0),
      [v(0), v(1), v(2)],
      [(v(3), ConstI64(0))],
      Jump(Edge(b(1), [v(3)])),
    ),
    BasicBlock(
      b(1),
      [v(4)],
      [(v(5), SignedLessI64(v(4), v(1)))],
      Branch(v(5), Edge(b(2)), Edge(b(6))),
    ),
    BasicBlock(b(2), [], [], Branch(v(2), Edge(b(3)), Edge(b(4)))),
    BasicBlock(b(3), [], [
      (v(6), LoadWord(v(0), .half)),
    ], Jump(Edge(b(5), [v(6)]))),
    BasicBlock(b(4), [], [
      (v(7), LoadWord(v(0), .byte)),
    ], Jump(Edge(b(5), [v(7)]))),
    BasicBlock(
      b(5),
      [v(8)],
      [(v(9), AddI64(v(4), v(8)))],
      Jump(Edge(b(1), [v(9)])),
    ),
    BasicBlock(b(6), [], [], Return(v(4))),
  ]);
  final blocks = RegisterAllocation(fn, bank).layout();
  expect(blocks.map((block) => block.id.index), [0, 4, 5, 1, 2, 3, 6]);
}

void _nativeLoop() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'repeat'), [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), ConstI64(0)), (v(3), ConstI64(1))],
      Jump(Edge(b(1), [v(1)])),
    ),
    BasicBlock(
      b(1),
      [v(4)],
      [(v(5), SubI64(v(4), v(3))), (v(6), EqualI64(v(5), v(2)))],
      Branch(v(6), Edge(b(3)), Edge(b(2))),
    ),
    BasicBlock(b(2), [], [
      (v(7), CallAddress(v(0), [v(5)])),
    ], Jump(Edge(b(1), [v(5)]))),
    BasicBlock(b(3), [], [], Return(v(5))),
  ]);
  final order = RegisterAllocation(f, bank).layout();
  expect(order.map((block) => block.id), [b(0), b(2), b(1), b(3)]);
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

/// Two ways into a block give it the same constant and one another.
void _sharedMoves() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'shared'), [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), ConstI64(7)), (v(3), ConstI64(9))],
      Branch(v(0), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [
      (v(4), StoreWord(v(1), v(0), .word)),
    ], Jump(Edge(b(5), [v(2)]))),
    BasicBlock(b(2), [], [], Branch(v(1), Edge(b(3)), Edge(b(4)))),
    BasicBlock(b(3), [], [
      (v(5), StoreWord(v(1), v(1), .word)),
    ], Jump(Edge(b(5), [v(3)]))),
    BasicBlock(b(4), [], [
      (v(6), StoreWord(v(1), v(0), .byte)),
    ], Jump(Edge(b(5), [v(2)]))),
    BasicBlock(b(5), [v(7)], [], Return(v(7))),
  ]);
  final order = RegisterAllocation(f, bank).layout();
  final at = order.indexWhere((block) => block.id == b(5));
  final moves = order[at - 1];
  expect(moves.definitions, isEmpty);
  final next = {
    for (final block in order)
      if (block.end case Jump(:final edge)) block.id.index: edge.block,
  };
  expect([next[1], next[3], next[4]], [moves.id, b(5), moves.id]);
}

/// The next link differs from the last one, which the exit still needs.
void _walkToLast() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'last'), [
    BasicBlock(b(0), [v(0)], const [], Jump(Edge(b(1), [v(0)]))),
    BasicBlock(
      b(1),
      [v(1)],
      [(v(2), LoadWord(v(1), .word))],
      Branch(v(2), Edge(b(1), [v(2)]), Edge(b(2))),
    ),
    BasicBlock(b(2), [], [], Return(v(1))),
  ]);
  final [entry, step, header, exit] = RegisterAllocation(f, bank).layout();
  expect([entry.id, header.id, exit.id], [b(0), b(1), b(2)]);
  expect((step.end as Jump).edge.block, b(1));
  expect((header.end as Branch).yes.block, step.id);
}

void _disjoint() {
  const v = ValueId.new, b = BlockId.new;
  const read = Declaration(library: 'example', name: 'read');
  RegisterAllocation allocate(bool through) => RegisterAllocation(
    LirFunction(Declaration(library: 'example', name: 'run'), [
      BasicBlock(
        b(0),
        [v(0), v(1), v(2)],
        [(v(3), CallDirect(read, []))],
        Branch(v(3), Edge(b(1)), Edge(b(3))),
      ),
      BasicBlock(b(1), [], [(v(4), CallDirect(read, []))], Jump(Edge(b(2)))),
      BasicBlock(b(2), [], [
        (v(5), CallDirect(read, [])),
        (v(6), AddI64(v(1), v(2))),
        (v(7), AddI64(v(4), v(6))),
        if (through) (v(8), AddI64(v(7), v(0))),
      ], Return(through ? v(8) : v(7))),
      BasicBlock(b(3), [], [], Return(v(0))),
    ]),
    bank,
  );

  final exclusive = allocate(false);
  expect(exclusive.slots, 0);
  expect(exclusive.locations[v(4)], exclusive.locations[v(0)]);
  // Reading the input past the second call makes all four overlap.
  expect(allocate(true).slots, 1);
}

void _floatingTests() {
  test('only scalar arithmetic may move a copy to the floating bank', _copies);
  test('portable product temporaries count toward the frame', _products);
  test('only exclusively floating joins use the floating bank', _joins);
  test('a sum of nested loops stays in the floating bank', _nestedSum);
}

void _joins() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'join'), [
    BasicBlock(b(0), [v(0), v(1)], [], Jump(Edge(b(1), [v(0), v(1)]))),
    BasicBlock(
      b(1),
      [v(2), v(3)],
      [(v(4), BinaryF64(.multiply, v(2), v(3))), (v(5), AndI64(v(4), v(3)))],
      Return(v(5)),
    ),
  ]);
  final plan = RegisterAllocation(f, bank);
  expect(_members(plan.doubles), [v(2), v(4)]);
}

void _nestedSum() {
  const v = ValueId.new, b = BlockId.new;
  // An inner loop takes the sum from the outer one and gives it back.
  RegisterAllocation sum(WordOp use) => RegisterAllocation(
    LirFunction(Declaration(library: 'test', name: 'sum'), [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [(v(2), BinaryF64(.multiply, v(1), v(1)))],
        Jump(Edge(b(1), [v(2)])),
      ),
      BasicBlock(b(1), [v(3)], [], Jump(Edge(b(2), [v(3)]))),
      BasicBlock(
        b(2),
        [v(4)],
        [(v(5), BinaryF64(.add, v(4), v(4)))],
        Branch(v(0), Edge(b(2), [v(5)]), Edge(b(3), [v(5)])),
      ),
      BasicBlock(
        b(3),
        [v(6)],
        [(v(7), use)],
        Branch(v(0), Edge(b(1), [v(6)]), Edge(b(4))),
      ),
      BasicBlock(b(4), [], [], Return(v(7))),
    ]),
    bank,
  );
  expect(
    _members(sum(BinaryF64(.add, v(6), v(6))).doubles),
    containsAll([v(3), v(4), v(6)]),
  );
  expect(sum(AndI64(v(6), v(6))).doubles.contains(v(6)), isFalse);
}

void _products() {
  const v = ValueId.new;
  final body = LirFunction(Declaration(library: 'test', name: 'error'), [
    BasicBlock(
      const BlockId(0),
      [v(0), v(1)],
      [
        (v(2), BinaryF64(.multiply, v(0), v(1))),
        (v(3), ProductF64(.residual, v(0), v(1), v(2))),
      ],
      Return(v(3)),
    ),
  ], signature: const CallSignature(doubles: {0, 1}, returnsDouble: true));
  final split = separateProducts(body);
  expect(usesProducts(split), isFalse);
  expect(split.valueLimit, greaterThan(body.valueLimit));
  expect(split.blocks.single.end, same(body.blocks.single.end));
}

void _copies() {
  const v = ValueId.new;
  final f = LirFunction(Declaration(library: 'test', name: 'bank'), [
    BasicBlock(
      BlockId(0),
      [v(0), v(1)],
      [
        (v(2), CopyI64(v(0))),
        (v(3), CopyI64(v(0))),
        (v(4), CopyI64(v(1))),
        (v(5), BinaryF64(.multiply, v(2), v(3))),
        (v(6), BinaryF64(.add, v(4), v(5))),
        (v(7), XorI64(v(6), v(3))),
      ],
      Return(v(7)),
    ),
  ], signature: const CallSignature(references: {1}));
  final plan = RegisterAllocation(f, bank);
  expect(_members(plan.doubles), [v(2), v(5), v(6)]);
  expect(plan.references.contains(v(4)), isTrue);
}

void _laneMoves() {
  const word = Location.inRegister(3);
  // The second word of the lanes goes where the other value still is.
  final (slot, lanes) = (Location.inSlot(5), Location.inSlot(4));
  final moves = sequenceMoves([
    Move(const .inRegister(9), lanes, wide: true),
    Move(slot, word),
  ]);
  expect(moves.map((m) => m.to), [word, lanes]);
}

List<ValueId> _members(ValueSet values) => [
  for (var i = 0; i < 16; i++)
    if (values.contains(ValueId(i))) ValueId(i),
];
