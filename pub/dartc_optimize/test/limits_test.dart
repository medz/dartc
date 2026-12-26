import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _name = Declaration(library: 'test', name: 'limits');
const _fails = Declaration(library: 'test', name: 'fails');
const _seen = Declaration(library: 'test', name: 'seen');

/// How many checks stay in a loop from [start] to a parameter that adds up the
/// elements at [offset] from its counter. With [hasNumbers] the loop itself
/// defines numbers for its end and for the length.
int _checks({
  int start = 0,
  int offset = 0,
  bool calls = false,
  bool hasNumbers = false,
}) {
  const list = ValueId(0), length = ValueId(1), end = ValueId(2);
  const first = ValueId(3), zero = ValueId(4), i = ValueId(5);
  const sum = ValueId(6), goes = ValueId(7), by = ValueId(8), at = ValueId(9);
  const isInside = ValueId(10), element = ValueId(11), next = ValueId(12);
  const one = ValueId(13), more = ValueId(14), fails = ValueId(15);
  const seen = ValueId(16), five = ValueId(17), nine = ValueId(18);
  const b = BlockId.new;
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [list, length, end],
      [(first, IntLiteral(start)), (zero, IntLiteral(0))],
      Jump(Edge(b(1), [first, zero])),
    ),
    BasicBlock(
      b(1),
      [i, sum],
      [(five, IntLiteral(5)), (goes, IntLess(i, hasNumbers ? five : end))],
      Branch(goes, Edge(b(2)), Edge(b(5))),
    ),
    BasicBlock(b(2), [], [
      if (calls) (seen, StaticCall(_seen, const [])),
      (by, IntLiteral(offset)),
      (at, IntAdd(i, by)),
      (nine, IntLiteral(9)),
      (isInside, IntBelow(at, hasNumbers ? nine : length)),
    ], Branch(isInside, Edge(b(3)), Edge(b(4)))),
    BasicBlock(b(3), [], [
      (element, ReadElement(list, at, reference: false)),
      (next, IntAdd(sum, element)),
      (one, IntLiteral(1)),
      (more, IntAdd(i, one)),
    ], Jump(Edge(b(1), [more, next]))),
    BasicBlock(
      b(4),
      [],
      [
        (fails, StaticCall(_fails, [at, list])),
      ],
      Return(fails),
      cold: true,
    ),
    BasicBlock(b(5), [], [], Return(sum)),
  ], signature: const CallSignature(references: {0})).settleLoops();
  expect(_isDefinedBeforeUse(f), isTrue);
  return f.operations.values.whereType<IntBelow>().length;
}

/// Whether every way to a use of a value passes the block that defines it.
bool _isDefinedBeforeUse(MirFunction f) {
  final homes = {
    for (final b in f.blocks) ...{
      for (final p in b.parameters) p: b.id,
      for (final (v, _) in b.definitions) v: b.id,
    },
  };
  return f.blocks.every(
    (b) => [
      for (final (_, op) in b.definitions) ...op.inputs,
      ...b.end.inputs,
    ].every((v) => f.dominators.dominates(homes[v]!, b.id)),
  );
}

void main() {
  test('a loop ends where its index would fail', () {
    expect(_checks(), 0);
    expect(_checks(offset: 3), 0);
    expect(_checks(start: 2, offset: -2), 0);
  });
  test('an index that can be negative is checked on each trip', () {
    expect(_checks(offset: -1), 1);
    expect(_checks(start: -1), 1);
  });
  test('numbers of the loop serve before it too', () {
    expect(_checks(hasNumbers: true), 0);
  });
  test('what is seen before the check stays before it', () {
    expect(_checks(calls: true), 1);
  });
}
