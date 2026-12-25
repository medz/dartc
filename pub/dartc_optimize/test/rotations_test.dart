import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _name = Declaration(library: 'test', name: 'rotations');
const _low = 0xffffffff;

/// The operations left of `(x & source) >> right | (x & source) << left & part`
/// under a mask of `all`.
Iterable<MirOp> _joined({
  int source = _low,
  int right = 7,
  int left = 25,
  int part = _low,
  int all = -1,
}) {
  final numbers = [source, right, left, part, all];
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        for (final (i, n) in numbers.indexed) (v(1 + i), IntLiteral(n)),
        (v(6), IntAnd(v(0), v(1))),
        (v(7), IntShiftRight(v(6), v(2))),
        (v(8), IntShiftLeft(v(6), v(3))),
        (v(9), IntAnd(v(8), v(4))),
        (v(10), IntOr(v(7), v(9))),
        (v(11), IntAnd(v(10), v(5))),
      ],
      Return(v(11)),
    ),
  ]);
  return _operations(f.optimize());
}

Iterable<MirOp> _operations(MirFunction f) => [
  for (final block in f.blocks)
    for (final (_, op) in block.definitions)
      if (op is! IntLiteral) op,
];

void main() {
  test('two shifts of a word of 32 bits are a rotation', () {
    for (final operations in [_joined(), _joined(part: -1, all: _low)]) {
      final rotation = operations.single as IntRotateRight32;
      expect(rotation.left, v(0));
    }
  });

  test('other shifts stay', () {
    for (final operations in [
      // The bits from the high half would move into the low one.
      _joined(source: -1),
      _joined(source: 0x1ffffffff),
      // The left part has bits in the high half.
      _joined(part: -1),
      _joined(left: 24),
      _joined(right: 32, left: 0),
      _joined(right: 40, left: -8),
    ]) {
      expect(operations.whereType<IntRotateRight32>(), isEmpty);
    }
  });

  test('a loop keeps a word of 32 bits', () {
    // The word is an element of 32 bits or, after a round, `next`.
    MirFunction loop(MirOp next) => MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [(v(2), IntLiteral(0)), (v(3), ReadSpan(v(0), v(1), v(2), bytes: 4))],
        Jump(Edge(b(1), [v(3)])),
      ),
      BasicBlock(
        b(1),
        [v(4)],
        [
          (v(5), IntLiteral(_low)),
          (v(6), IntLiteral(7)),
          (v(7), IntLiteral(25)),
          (v(8), IntShiftRight(v(4), v(6))),
          (v(9), IntShiftLeft(v(4), v(7))),
          (v(10), IntAnd(v(9), v(5))),
          (v(11), IntOr(v(8), v(10))),
          (v(12), IntAdd(v(11), v(1))),
          (v(13), next),
        ],
        Branch(v(12), Edge(b(1), [v(13)]), Edge(b(2))),
      ),
      BasicBlock(b(2), [], [], Return(v(12))),
    ]);
    int rotations(MirOp next) =>
        _operations(loop(next).optimize()).whereType<IntRotateRight32>().length;
    expect(rotations(IntAnd(v(12), v(5))), 1);
    expect(rotations(IntXor(v(11), v(4))), 1);
    expect(rotations(IntXor(v(12), v(4))), 0);
  });
}

ValueId v(int i) => ValueId(i);
BlockId b(int i) => BlockId(i);
