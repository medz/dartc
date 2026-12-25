import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _name = Declaration(library: 'test', name: 'checks');
const _fails = Declaration(library: 'test', name: 'fails');

/// The checks that stay of those that `offsets` from an index are below a
/// length, or that they are themselves. The index is not negative if it
/// `isMasked`.
int _checks(
  List<int> offsets, {
  bool areAlone = false,
  bool isMasked = true,
  bool writes = false,
}) {
  const b = BlockId.new;
  var next = 3;
  ValueId v() => ValueId(next++);
  const list = ValueId(0), length = ValueId(1), number = ValueId(2);
  final mask = v(), masked = v();
  final index = isMasked ? masked : number;
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [list, length, number],
      [(mask, IntLiteral(255)), (masked, IntAnd(number, mask))],
      Jump(Edge(b(1))),
    ),
    for (final (i, offset) in offsets.indexed)
      ...() {
        final by = v(), at = v(), isInside = v(), fails = v();
        return <BasicBlock<MirOp>>[
          BasicBlock(b(1 + 2 * i), [], [
            if (writes && i > 0)
              (v(), WriteElement(list, index, index, reference: false)),
            (by, IntLiteral(offset)),
            (at, IntAdd(index, by)),
            (isInside, IntBelow(areAlone ? by : at, length)),
          ], Branch(isInside, Edge(b(3 + 2 * i)), Edge(b(2 + 2 * i)))),
          BasicBlock(
            b(2 + 2 * i),
            [],
            [
              (fails, StaticCall(_fails, [areAlone ? by : at, list])),
            ],
            Return(fails),
            cold: true,
          ),
        ];
      }(),
    BasicBlock(b(1 + 2 * offsets.length), [], [], Return(list)),
  ], signature: const CallSignature(references: {0})).settleLoops();
  return f.operations.values.whereType<IntBelow>().length;
}

void main() {
  test('one check covers indices at equal distances', () {
    expect(_checks([1, 2, 3, 4]), 1);
    expect(_checks([8, 16, 24]), 1);
    expect(_checks([1, 2, 3, 11, 19]), 2);
    expect(_checks([0, 1, 2, 3], areAlone: true), 1);
  });
  test('checks whose first failure is not computed stay', () {
    expect(_checks([1, 4, 7]), 3);
    expect(_checks([4, 3]), 2);
  });
  test('a check that something seen follows stays', () {
    expect(_checks([1, 2, 3], writes: true), 3);
  });
  test('the first of several can show that an index is not negative', () {
    expect(_checks([1, 2, 3], isMasked: false), 2);
  });
}
