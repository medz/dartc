import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:dartc_isa/moves.dart';
import 'package:test/test.dart';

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
        _bank,
      );
      expect(plan.locations[v(3)], plan.locations[v(5)]);
      expect(plan.saved, hasLength(1));
    },
  );

  test('a value whose slot takes no instruction gives way', _freeSlot);
  test('an idle value gives way to a chain of short ones', _chain);
  test('a value read in one arm gives way to one read in both', _arms);
  test('what a loop only passes on leaves its register first', _passedOn);
  test('a value leaves its register to a later one', _exchange);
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
    _bank,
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
    _bank,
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
  final locations = RegisterAllocation(f, _bank).locations;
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
  final blocks = RegisterAllocation(fn, _bank).layout();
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
  final order = RegisterAllocation(f, _bank).layout();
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
  final order = RegisterAllocation(f, _bank).layout();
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
  final order = RegisterAllocation(f, _bank).layout();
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
  final order = RegisterAllocation(f, _bank).layout();
  final ids = [
    for (final block in order)
      if (block.id.index < 6) block.id.index,
  ];
  expect(ids, [0, 1, 2, 5, 3, 4]);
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
  final order = RegisterAllocation(f, _bank).layout();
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
  final [entry, step, header, exit] = RegisterAllocation(f, _bank).layout();
  expect([entry.id, header.id, exit.id], [b(0), b(1), b(2)]);
  expect((step.end as Jump).edge.block, b(1));
  expect((header.end as Branch).yes.block, step.id);
}

/// A loop that adds more words from before it than there are registers. Each
/// word and each sum is read once a trip, but a sum would be stored too.
void _passedOn() {
  const v = ValueId.new, b = BlockId.new;
  final count = _bank.words.length;
  final words = [for (var i = 0; i < count; i++) v(100 + i)];
  final sums = [for (var i = 0; i < count; i++) v(200 + i)];
  final plan = RegisterAllocation(
    LirFunction(Declaration(library: 'example', name: 'run'), [
      BasicBlock(
        b(0),
        [v(0)],
        [for (var i = 0; i < count; i++) (v(i + 1), LoadWord(v(0), .word))],
        Jump(Edge(b(1), [v(0), for (var i = 0; i < count; i++) v(i + 1)])),
      ),
      BasicBlock(
        b(1),
        [v(50), ...words],
        [
          for (var i = 0; i < count; i++)
            (sums[i], AddI64(i == 0 ? v(50) : sums[i - 1], words[i])),
        ],
        Branch(sums.last, Edge(b(1), [sums.last, ...words]), Edge(b(2))),
      ),
      BasicBlock(b(2), [], [], Return(sums.last)),
    ]),
    _bank,
  );
  bool isRegister(ValueId v) => plan.locations[v]!.isRegister;
  expect(sums.every(isRegister), isTrue);
  expect(words.every(isRegister), isFalse);
}

/// Four words live across calls, three preserved registers. The results of calls
/// can go where they are kept, but a loaded word would need a store.
void _freeSlot() {
  const v = ValueId.new, b = BlockId.new;
  const read = Declaration(library: 'example', name: 'read');
  final plan = RegisterAllocation(
    LirFunction(Declaration(library: 'example', name: 'run'), [
      BasicBlock(
        b(0),
        [v(0)],
        [
          (v(1), LoadWord(v(0), .word)),
          (v(2), CallDirect(read, [])),
          (v(3), CallDirect(read, [])),
          (v(4), CallDirect(read, [])),
          (v(5), CallDirect(read, [])),
          (v(6), AddI64(v(2), v(3))),
          (v(7), AddI64(v(6), v(4))),
          (v(8), AddI64(v(7), v(4))),
          (v(9), StoreWord(v(1), v(8), .word)),
        ],
        Return(v(5)),
      ),
    ]),
    _bank,
  );
  bool isRegister(ValueId v) => plan.locations[v]!.isRegister;
  expect(isRegister(v(1)), isTrue);
  expect([v(2), v(3)].where(isRegister), hasLength(1));
  expect(isRegister(v(4)), isTrue);
}

/// As many words as there are registers live past sums of which each is read
/// only by the next. A slot for one of the words serves all of the sums.
void _chain() {
  const v = ValueId.new, b = BlockId.new;
  final count = _bank.words.length;
  final words = [for (var i = 0; i < count; i++) v(10 + i)];
  final sums = [for (var i = 0; i < 8; i++) v(20 + i)];
  final plan = RegisterAllocation(
    LirFunction(Declaration(library: 'example', name: 'run'), [
      BasicBlock(
        b(0),
        [v(0)],
        [
          for (final (i, w) in words.indexed) (w, LoadWord(v(0), .word, 8 * i)),
          for (final (i, sum) in sums.indexed)
            (sum, AddI64(i == 0 ? words.first : sums[i - 1], words.first)),
          for (final (i, w) in words.indexed)
            (v(30 + i), AddI64(i == 0 ? sums.last : v(29 + i), w)),
        ],
        Return(v(29 + count)),
      ),
    ]),
    _bank,
  );
  bool isRegister(ValueId v) => plan.locations[v]!.isRegister;
  expect(sums.every(isRegister), isTrue);
  expect(isRegister(words.first), isTrue);
  expect(words.where(isRegister), hasLength(count - 1));
}

/// One word more than there are registers lives through a loop. Every trip reads
/// all of them once, but the last one only in one of two arms.
void _arms() {
  const v = ValueId.new, b = BlockId.new;
  final count = _bank.words.length;
  final words = [for (var i = 0; i < count; i++) v(10 + i)];
  final plan = RegisterAllocation(
    LirFunction(Declaration(library: 'example', name: 'run'), [
      BasicBlock(
        b(0),
        [v(0)],
        [for (final (i, w) in words.indexed) (w, LoadWord(v(0), .word, 8 * i))],
        Jump(Edge(b(1))),
      ),
      BasicBlock(b(1), [], [
        for (final (i, w) in words.indexed.take(count - 1))
          (v(20 + i), StoreWord(w, w, .word)),
        (v(1), LoadWord(words.first, .word)),
      ], Branch(v(1), Edge(b(2)), Edge(b(3)))),
      BasicBlock(b(2), [], [
        (v(2), StoreWord(words.last, words.last, .word)),
      ], Jump(Edge(b(3)))),
      BasicBlock(b(3), [], [
        (v(3), LoadWord(words.first, .word)),
      ], Branch(v(3), Edge(b(1)), Edge(b(4)))),
      BasicBlock(b(4), [], [], Return(words.first)),
    ]),
    _bank,
  );
  bool isRegister(ValueId v) => plan.locations[v]!.isRegister;
  expect(words.where((w) => !isRegister(w)), [words.last]);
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
    _bank,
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
  final plan = RegisterAllocation(f, _bank);
  expect(plan.doubles, {v(2), v(4)});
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
    _bank,
  );
  expect(
    sum(BinaryF64(.add, v(6), v(6))).doubles,
    containsAll([v(3), v(4), v(6)]),
  );
  expect(sum(AndI64(v(6), v(6))).doubles, isNot(contains(v(6))));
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
  final plan = RegisterAllocation(f, _bank);
  expect(plan.doubles, unorderedEquals([v(2), v(5), v(6)]));
  expect(plan.references, contains(v(4)));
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
