import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:test/test.dart';

import 'support/bank.dart';

void main() {
  test('a value whose slot takes no instruction gives way', _freeSlot);
  test('an idle value gives way to a chain of short ones', _chain);
  test('a value read in one arm gives way to one read in both', _arms);
  test('what a loop only passes on leaves its register first', _passedOn);
  test('hundreds of values in slots leave them to as many others', _hundreds);
}

/// The results of 400 calls, then their sum, and the same again. The slots of
/// the first ones serve the second ones.
void _hundreds() {
  const v = ValueId.new, count = 400;
  const read = Declaration(library: 'example', name: 'read');
  final groups = [
    for (final first in [0, 2 * count])
      [for (var i = 0; i < count; i++) v(first + i)],
  ];
  final plan = RegisterAllocation(
    LirFunction(Declaration(library: 'example', name: 'run'), [
      BasicBlock(BlockId(0), [], [
        for (final group in groups) ...[
          for (final value in group) (value, CallDirect(read, [])),
          for (final (i, value) in group.indexed)
            (
              v(value.index + count),
              AddI64(i == 0 ? value : v(value.index + count - 1), value),
            ),
        ],
      ], Return(v(4 * count - 1))),
    ]),
    bank,
  );
  for (final group in groups) {
    final places = {for (final value in group) plan.locations[value]!};
    expect(places, hasLength(count));
  }
  expect(plan.slots, lessThanOrEqualTo(count));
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
    bank,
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
  final count = bank.words.length;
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
    bank,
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
  final count = bank.words.length;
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
    bank,
  );
  bool isRegister(ValueId v) => plan.locations[v]!.isRegister;
  expect(words.where((w) => !isRegister(w)), [words.last]);
}

/// A loop that adds more words from before it than there are registers. Each
/// word and each sum is read once a trip, but a sum would be stored too.
void _passedOn() {
  const v = ValueId.new, b = BlockId.new;
  final count = bank.words.length;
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
    bank,
  );
  bool isRegister(ValueId v) => plan.locations[v]!.isRegister;
  expect(sums.every(isRegister), isTrue);
  expect(words.every(isRegister), isFalse);
}
