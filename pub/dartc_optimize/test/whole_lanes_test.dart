import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _id = Declaration(library: 'test', name: 'f');
const _v = ValueId.new, _b = BlockId.new;

/// Adds lanes to themselves until a count ends, from the halves that the
/// parameters are, and returns one. The way back passes [low] and [high].
MirFunction _sum({
  ValueId low = const ValueId(8),
  ValueId high = const ValueId(9),
}) => MirFunction(_id, [
  BasicBlock(
    _b(0),
    [_v(0), _v(1), _v(2)],
    const [],
    Jump(Edge(_b(1), [_v(0), _v(1), _v(2)])),
  ),
  BasicBlock(
    _b(1),
    [_v(3), _v(4), _v(5)],
    const [],
    Branch(_v(5), Edge(_b(2), const []), Edge(_b(3), const [])),
  ),
  BasicBlock(_b(2), const [], [
    (_v(6), JoinedHalves(_v(3), _v(4))),
    (
      _v(7),
      LanesArithmetic(LaneArithmetic.add, AccessWidth.word32, _v(6), _v(6)),
    ),
    (_v(8), HalfOf(_v(7), 0)),
    (_v(9), HalfOf(_v(7), 1)),
    (_v(10), IntLiteral(1)),
    (_v(11), IntSubtract(_v(5), _v(10))),
  ], Jump(Edge(_b(1), [low, high, _v(11)]))),
  BasicBlock(_b(3), const [], const [], Return(_v(3))),
]);

/// How many values the head of the loop takes, and how often the loop joins
/// halves and takes some apart.
(int, int, int) _shape(MirFunction f) {
  final way = f.blocks.singleWhere(
    (b) => b.definitions.any((d) => d.$2 is LanesArithmetic),
  );
  final head = f.blockTable[way.end.edges.single.block]!;
  final ops = [
    for (final b in {head, way}) ...b.definitions.map((d) => d.$2),
  ];
  return (
    head.parameters.length,
    ops.whereType<JoinedHalves>().length,
    ops.whereType<HalfOf>().length,
  );
}

void main() {
  test('a loop passes lanes as one value', () {
    expect(_shape(_sum()), (3, 1, 2));
    final whole = _sum().settleLoops();
    // The half that it returns.
    expect(_shape(whole), (2, 0, 1));
    expect(whole.blocks.first.definitions.single.$2, isA<JoinedHalves>());
  });

  test('halves that change places stay two values', () {
    final swapped = _sum(low: _v(9), high: _v(8));
    expect(_shape(swapped.settleLoops()), (3, 1, 2));
  });
}
