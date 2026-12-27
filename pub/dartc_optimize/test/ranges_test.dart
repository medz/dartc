import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _name = Declaration(library: 'test', name: 'ranges');

/// The index checks that stay in a loop over a list, which
/// starts at `start`, runs while `more` holds, or until it does, and moves by
/// `step`.
int _checks({
  required int start,
  required int step,
  required BinaryWord Function(ValueId index, ValueId length) more,
  bool until = false,
}) {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), NewArray(5, v(0), reference: false)),
        (v(2), IntLiteral(start)),
        (v(3), IntAdd(v(0), v(2))),
        (v(4), IntLiteral(step)),
        (v(5), IntLiteral(0)),
      ],
      Jump(Edge(b(1), [step > 0 ? v(2) : v(3)])),
    ),
    BasicBlock(
      b(1),
      [v(6)],
      [(v(7), more(v(6), step > 0 ? v(0) : v(5)))],
      Branch(v(7), Edge(b(until ? 4 : 2)), Edge(b(until ? 2 : 4))),
    ),
    BasicBlock(b(2), [], [
      (v(8), IntBelow(v(6), v(0))),
    ], Branch(v(8), Edge(b(3)), Edge(b(5)))),
    BasicBlock(b(3), [], [
      (v(9), WriteElement(v(1), v(6), v(6), reference: false)),
      (v(10), IntAdd(v(6), v(4))),
    ], Jump(Edge(b(1), [v(10)]))),
    BasicBlock(b(4), [], [], Return(v(5))),
    BasicBlock(b(5), [], [], Return(v(4))),
  ]).optimize();
  return f.blocks
      .expand((b) => b.definitions)
      .where((d) => d.$2 is IntBelow)
      .length;
}

void main() {
  test('counting up to the length stays inside', () {
    expect(_checks(start: 0, step: 1, more: IntLess.new), 0);
    expect(_checks(start: 3, step: 2, more: IntLess.new), 0);
  });
  test('counting by one stops at the length it starts below', () {
    int checks(int start, int step) =>
        _checks(start: start, step: step, more: WordEquals.new, until: true);
    expect(checks(0, 1), 0);
    expect(checks(1, 1), 1);
    expect(checks(0, 2), 1);
  });
  test('counting from a negative index does not', () {
    expect(_checks(start: -1, step: 1, more: IntLess.new), 1);
  });
  test('counting down from the last index stays inside', () {
    BinaryWord above(ValueId i, ValueId zero) => IntLess(zero, i);
    expect(_checks(start: -1, step: -1, more: above), 0);
    expect(_checks(start: 0, step: -1, more: above), 1);
  });
  test('only an index written on every path can count down to zero', () {
    expect(_testsSign(bypass: false), isFalse);
    expect(_testsSign(bypass: true), isTrue);
  });
  test('one index inside shows another that is as far below', _near);
  test('a dividend known to be even or not negative is shifted', () {
    expect(_halves((x, one) => IntAnd(x, one)), isTrue);
    expect(_halves((x, zero) => IntLess(x, zero), limit: 0), isTrue);
    expect(_halves((x, five) => IntLess(x, five), limit: 5), isTrue);
    expect(_halves((x, least) => IntLess(x, least), limit: -5), isFalse);
  });
  test('a shift by a count shown to be below 64 takes its low bits', () {
    // 64 less the zeros above a number is from 0 to 64.
    expect(_masks(IntShiftLeft.new, 64), isFalse);
    expect(_masks(IntShiftLeft.new, 63), isTrue);
    expect(_masks(IntShiftRight.new, 63), isTrue);
    expect(_masks(IntShiftRight.new, -1), isFalse);
  });
  test('a word that is not zero has less than 64 zeros above its ones', () {
    expect(_masksAbove(tested: true), isTrue);
    expect(_masksAbove(tested: false), isFalse);
  });
  test('a remainder of a number that is not negative says so', () {
    expect(_natural(IntAnd.new, 0xffff), isTrue);
    expect(_natural(IntSubtract.new, 1), isFalse);
    // Products of remainders by 2^31 are ints, and by 2^32 they can wrap.
    expect(_natural(IntAnd.new, (1 << 31) - 1, squares: true), isTrue);
    expect(_natural(IntAnd.new, (1 << 32) - 1, squares: true), isFalse);
  });
  test('one more than an index is not zero', () {
    expect(_testsNext(0), isFalse);
    expect(_testsNext(-1), isTrue);
  });
  test('a product keeps the bounds of its factor, rounded outward', () {
    // Twice a number from 0 to 31 is a number from 0 to 62.
    expect(
      [
        for (final n in [0, 1, 62, 63]) _doubled(n),
      ],
      [false, null, null, true],
    );
  });
}

/// Count down until zero, comparing with a literal in the loop header.
/// If [bypass] is set, one path skips the write and can start below zero.
bool _testsSign({required bool bypass}) {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0), v(1), v(2)],
      [],
      bypass ? Branch(v(2), Edge(b(1)), Edge(b(2), [v(1)])) : Jump(Edge(b(1))),
    ),
    BasicBlock(b(1), [], [
      (v(3), WriteElement(v(0), v(1), v(1), reference: false)),
    ], Jump(Edge(b(2), [v(1)]))),
    BasicBlock(
      b(2),
      [v(4)],
      [(v(5), IntLiteral(0)), (v(6), WordEquals(v(4), v(5)))],
      Branch(v(6), Edge(b(4)), Edge(b(3))),
    ),
    BasicBlock(b(3), [], [
      (v(7), IntLiteral(1)),
      (v(8), IntSubtract(v(4), v(7))),
      (v(9), IntLess(v(8), v(5))),
    ], Branch(v(9), Edge(b(5)), Edge(b(2), [v(8)]))),
    BasicBlock(b(4), [], [], Return(v(5))),
    BasicBlock(b(5), [], [], Return(v(8))),
  ]).optimize();
  return f.operations.values.any((op) => op is IntLess);
}

/// Whether `x << leadingZeros(x)` needs no test of the count, after a test
/// that x is not zero if [tested].
bool _masksAbove({required bool tested}) {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [
        (v(2), IntLiteral(0)),
        (v(3), WordEquals(v(tested ? 0 : 1), v(2))),
        (v(4), IntLess(v(1), v(2))),
      ],
      Branch(v(3), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [], Return(v(4))),
    BasicBlock(b(2), [], [
      (v(5), BitCount(.leadingZeros, v(0))),
      (v(6), IntShiftLeft(v(0), v(5))),
    ], Return(v(6))),
  ]).optimize();
  return f.operations.values.any((op) => op is IntAnd);
}

/// Whether the remainder of what [make] gives of a number and [n], or of the
/// square of that, is known to be one of a number that is not negative.
bool _natural(
  BinaryWord Function(ValueId x, ValueId n) make,
  int n, {
  bool squares = false,
}) {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_name, [
    BasicBlock(b(0), [v(0), v(1)], [], Branch(v(1), Edge(b(1)), Edge(b(2)))),
    BasicBlock(b(1), [], [
      (v(2), IntLiteral(n)),
      (v(3), make(v(0), v(2))),
      (v(4), IntMultiply(v(3), v(3))),
      (v(5), IntModulo(v(squares ? 4 : 3), v(1))),
    ], Return(v(5))),
    BasicBlock(b(2), [], [], Return(v(0))),
  ]).optimize();
  return f.operations.values.whereType<IntModulo>().single.natural;
}

/// Whether a loop that counts up from [start] still tests that the next index
/// is not zero.
bool _testsNext(int start) {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0)],
      [(v(1), IntLiteral(start)), (v(2), IntLiteral(1))],
      Jump(Edge(b(1), [v(1)])),
    ),
    BasicBlock(
      b(1),
      [v(3)],
      [(v(4), IntLess(v(3), v(0)))],
      Branch(v(4), Edge(b(2)), Edge(b(3))),
    ),
    BasicBlock(b(2), [], [
      (v(5), IntAdd(v(3), v(2))),
    ], Branch(v(5), Edge(b(1), [v(5)]), Edge(b(3)))),
    BasicBlock(b(3), [], [], Return(v(3))),
  ]).optimize();
  return f.blocks.where((b) => b.end is Branch).length > 1;
}

/// Whether `x << n - leadingZeros(x)` needs no test of the count, once it is
/// known not to be negative.
bool _masks(BinaryWord Function(ValueId x, ValueId count) shift, int n) {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), IntLiteral(n)),
        (v(2), BitCount(.leadingZeros, v(0))),
        (v(3), IntSubtract(v(1), v(2))),
        (v(4), IntLiteral(0)),
        (v(5), IntLess(v(3), v(4))),
      ],
      Branch(v(5), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [], Return(v(4))),
    BasicBlock(b(2), [], [(v(6), shift(v(0), v(3)))], Return(v(6))),
  ]).optimize();
  return f.operations.values.any((op) => op is IntAnd);
}

/// Whether `(x & 31) * 2 < limit`, if that is known.
bool? _doubled(int limit) {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), IntLiteral(31)),
        (v(2), IntAnd(v(0), v(1))),
        (v(3), IntLiteral(2)),
        (v(4), IntMultiply(v(2), v(3))),
        (v(5), IntLiteral(limit)),
        (v(6), IntLess(v(4), v(5))),
      ],
      Branch(v(6), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [(v(7), IntLiteral(1))], Return(v(7))),
    BasicBlock(b(2), [], [(v(8), IntLiteral(0))], Return(v(8))),
  ]).optimize();
  return switch (f.blocks) {
    [BasicBlock(definitions: [(_, IntLiteral(:final value))])] => value == 1,
    _ => null,
  };
}

/// Whether `x ~/ 2` is a shift where [test] of x and [limit] is false.
bool _halves(
  BinaryWord Function(ValueId x, ValueId limit) test, {
  int limit = 1,
}) {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0)],
      [(v(1), IntLiteral(limit)), (v(2), test(v(0), v(1)))],
      Branch(v(2), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [], Return(v(0))),
    BasicBlock(b(2), [], [
      (v(3), IntLiteral(2)),
      (v(4), IntQuotient(v(0), v(3))),
    ], Return(v(4))),
  ]).optimize();
  return !f.operations.values.any((op) => op is IntQuotient);
}

void _near() {
  // Two elements before that of the counter, and then another one.
  int checks({required int start, required int next}) {
    const v = ValueId.new, b = BlockId.new;
    final f = MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [(v(2), IntLiteral(start))],
        Jump(Edge(b(1), [v(2)])),
      ),
      BasicBlock(
        b(1),
        [v(3)],
        [
          (v(4), IntLiteral(2)),
          (v(5), IntSubtract(v(3), v(4))),
          (v(6), ElementCount(v(0), bytes: 8)),
          (v(7), IntBelow(v(5), v(6))),
        ],
        Branch(v(7), Edge(b(2)), Edge(b(4))),
      ),
      BasicBlock(b(2), [], [
        (v(8), IntLiteral(next)),
        (v(9), IntAdd(v(3), v(8))),
        (v(10), IntBelow(v(9), v(6))),
      ], Branch(v(10), Edge(b(3)), Edge(b(4)))),
      BasicBlock(b(3), [], [
        (v(11), IntLiteral(1)),
        (v(12), IntAdd(v(3), v(11))),
        (v(13), IntLess(v(12), v(1))),
      ], Branch(v(13), Edge(b(1), [v(12)]), Edge(b(4)))),
      BasicBlock(b(4), [], [], Return(v(0))),
    ], signature: const CallSignature(references: {0}, returnsReference: true));
    return f
        .optimize()
        .blocks
        .expand((b) => b.definitions)
        .where((d) => d.$2 is IntBelow)
        .length;
  }

  expect(checks(start: 16, next: -7), 1);
  expect(checks(start: 7, next: -7), 1);
  expect(checks(start: 6, next: -7), 2);
  expect(checks(start: 16, next: -1), 2);
}
