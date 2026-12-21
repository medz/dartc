import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _sum = (library: 'test', name: 'sum');

void main() {
  test('borrow only the final use of a private String', _stringOutput);
  test('borrow a checked slice only while the owner suffices', _stringSlice);
  test('a loop to the length of a String reads and checks it once', _length);
}

void _stringOutput() {
  const v = ValueId.new, b = BlockId.new;
  const tags = (
    none: 0,
    boolean: 1,
    integer: 2,
    floating: 3,
    narrow: 4,
    wide: 5,
  );
  const send = (library: 'test', name: 'send');
  const ref = CallSignature(references: {0});
  final writer = MirFunction(send, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), ConstantReference('prefix', text: '\ud834')),
        (v(2), JoinStrings([v(1), v(0)], tags)),
        (v(3), WriteString(v(2), error: true)),
      ],
      Return(v(3)),
    ),
  ], signature: ref);

  List<MirOp> output({bool shared = false, bool fits = true}) {
    final caller = MirFunction(
      (library: 'test', name: 'show'),
      [
        BasicBlock(
          b(0),
          [v(0)],
          [
            (v(1), ConstantReference('low', text: '\udd1e')),
            (
              v(2),
              StaticCall(integerString, [
                v(0),
              ], signature: stringSignatures[integerString]!),
            ),
            (v(3), JoinStrings([v(1), v(2)], tags)),
            if (shared) (v(4), WriteString(v(3))),
            (v(5), StaticCall(send, [v(3)], signature: ref)),
          ],
          Return(v(5)),
        ),
      ],
    );
    return projectStringOutputs(caller, {
      send: writer,
    }, reserve: (_) => fits).indexDefinitions().values.toList();
  }

  final [text, write] = output();
  expect((text as IntegerText).literals, ['𝄞', '']);
  expect(text.values, [v(0)]);
  expect((write as StaticCall).target, commandError);
  expect((output(shared: true).last as StaticCall).target, send);
  expect((output(fits: false).last as StaticCall).target, send);
}

void _stringSlice() {
  const v = ValueId.new;
  MirFunction project({required bool escape}) {
    final body = MirFunction(_sum, [
      BasicBlock(
        const BlockId(0),
        [v(0), v(1), v(2), v(3)],
        [
          (v(4), IntAdd(v(1), v(2))),
          (
            v(5),
            StaticCall(sliceString, [
              v(0),
              v(1),
              v(4),
            ], signature: stringSignatures[sliceString]!),
          ),
          (v(6), StringLength(v(5), 5)),
          if (escape) (v(7), StaticCall(consoleLine, [v(5)])),
          (v(8), StringUnit(v(5), v(3), 5)),
          (v(9), IntAdd(v(6), v(8))),
        ],
        Return(v(9)),
      ),
    ]);
    return LeafInliner({_sum: body}).borrowSlices(body, maxValues: 20);
  }

  final local = project(escape: false);
  expect(local.callees, isEmpty);
  final ops = local.indexDefinitions();
  final unit = ops[v(8)] as StringUnit;
  final at = ops[unit.index] as IntAdd;
  expect([unit.value, at.left, at.right], [v(0), v(1), v(3)]);
  expect((ops[v(9)] as IntAdd).left, v(2));
  expect(project(escape: true).callees, contains(sliceString));
}

/// `for (var i = 0; i < s.length; i++) sum += s.codeUnitAt(i);`
void _length() {
  const v = ValueId.new, b = BlockId.new;
  MirFunction scan({required int first}) => MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0)],
      [(v(1), IntLiteral(first)), (v(2), IntLiteral(0))],
      Jump(Edge(b(1), [v(1), v(2)])),
    ),
    BasicBlock(
      b(1),
      [v(3), v(4)],
      [(v(5), StringLength(v(0), 5)), (v(6), IntLess(v(3), v(5)))],
      Branch(v(6), Edge(b(2)), Edge(b(4))),
    ),
    BasicBlock(b(2), [], [
      (v(7), StringLength(v(0), 5)),
      (v(8), IntBelow(v(3), v(7))),
    ], Branch(v(8), Edge(b(3)), Edge(b(5)))),
    BasicBlock(b(3), [], [
      (v(9), StringUnit(v(0), v(3), 5)),
      (v(10), IntAdd(v(4), v(9))),
      (v(11), IntLiteral(1)),
      (v(12), IntAdd(v(3), v(11))),
    ], Jump(Edge(b(1), [v(12), v(10)]))),
    BasicBlock(b(4), [], [], Return(v(4))),
    BasicBlock(b(5), [], [(v(13), IntLiteral(-1))], Return(v(13))),
  ], signature: const CallSignature(references: {0})).optimize();
  for (final (first, checks) in [(0, 0), (-1, 1)]) {
    final f = scan(first: first);
    final [entry, ...rest] = f.blocks;
    bool length((ValueId, MirOp) d) => d.$2 is StringLength;
    expect(entry.definitions.where(length), hasLength(1));
    final ops = rest.expand((b) => b.definitions).toList();
    expect(ops.where(length), isEmpty);
    // A loop that starts below zero must still fail on its first read.
    expect(ops.where((d) => d.$2 is IntBelow), hasLength(checks));
  }
}
