import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _element = Declaration(library: 'test', name: 'element');
const _other = Declaration(library: 'test', name: 'other');
const _caller = Declaration(library: 'test', name: 'caller');
const _v = ValueId.new, _b = BlockId.new;

void main() {
  test('a loop has a copy for objects of the usual class', () {
    for (final (usual, copies) in [(9, 1), (null, 0)]) {
      final f = _sum(usual: usual);
      expect(f.dominators.loops, hasLength(1 + copies));
      // The copy calls nothing.
      expect(f.dominators.loops.values.where(_calls(f)), hasLength(1));
    }
  });

  test('a copy has no part in what else a loop calls', () {
    expect(_sum(calls: true).dominators.loops, hasLength(1));
  });

  test('an object that can be null is only asked for its class after that', () {
    for (final (before, nulls) in [
      (null, 1),
      (ReadField(_v(0), 0), 0),
      // This could be a number as well.
      (StaticCall(_other, [_v(0)]), null),
    ]) {
      final f = _sum(before: before);
      expect(f.dominators.loops, hasLength(nulls == null ? 1 : 2));
      expect(_operations(f).whereType<IsNull>(), hasLength(nulls ?? 0));
    }
  });

  test('no copy is for a class that does not get to the loop', () {
    for (final (least, loops) in [(9, 1), (10, 2)]) {
      expect(_sum(below: least).dominators.loops, hasLength(loops));
    }
  });
}

bool Function(Set<BlockId>) _calls(MirFunction f) =>
    (loop) => loop.any(
      (b) => f.blockTable[b]!.definitions.any((d) => d.$2 is StaticCall),
    );

Iterable<MirOp> _operations(MirFunction f) =>
    f.blocks.expand((b) => b.definitions).map((d) => d.$2);

/// `for (i = 0; i < n; i++) sum += element(object, i)`, after the operation
/// [before] and where the class is [below] a number, if there are such. An
/// element is a field and the index, or for few classes what a call gives.
MirFunction _sum({
  int? usual = 9,
  bool calls = false,
  MirOp? before,
  int? below,
}) {
  const signature = CallSignature(references: {0});
  final bodies = [
    MirFunction(_element, [
      BasicBlock(
        _b(0),
        [_v(0), _v(1)],
        [
          (_v(2), ClassTag(_v(0), usual: usual)),
          (_v(3), IntLiteral(5)),
          (_v(4), IntLess(_v(2), _v(3))),
        ],
        Branch(_v(4), Edge(_b(1)), Edge(_b(2))),
      ),
      BasicBlock(_b(1), [], [
        (_v(5), StaticCall(_other, [_v(1)])),
        (_v(6), StaticCall(_other, [_v(5)])),
      ], Jump(Edge(_b(3), [_v(6)]))),
      BasicBlock(_b(2), [], [
        (_v(7), ReadField(_v(0), 1)),
        (_v(8), IntAdd(_v(7), _v(1))),
      ], Jump(Edge(_b(3), [_v(8)]))),
      BasicBlock(_b(3), [_v(9)], [], Return(_v(9))),
    ], signature: signature),
    MirFunction(_caller, [
      BasicBlock(
        _b(0),
        [_v(0), _v(1)],
        [
          (_v(2), IntLiteral(0)),
          (_v(3), before ?? IntLiteral(1)),
          (_v(4), below == null ? IntLiteral(0) : ClassTag(_v(0))),
          (_v(5), IntLiteral(below ?? 1)),
          (_v(6), IntLess(_v(4), _v(5))),
        ],
        Branch(_v(6), Edge(_b(1), [_v(2), _v(2)]), Edge(_b(3), [_v(3)])),
      ),
      BasicBlock(
        _b(1),
        [_v(7), _v(8)],
        [(_v(9), IntLess(_v(7), _v(1)))],
        Branch(_v(9), Edge(_b(2)), Edge(_b(3), [_v(8)])),
      ),
      BasicBlock(_b(2), [], [
        (_v(10), StaticCall(_element, [_v(0), _v(7)], signature: signature)),
        (_v(11), IntAdd(_v(8), _v(10))),
        (_v(12), calls ? StaticCall(_other, [_v(11)]) : IntLiteral(1)),
        (_v(13), IntLiteral(1)),
        (_v(14), IntAdd(_v(7), _v(13))),
      ], Jump(Edge(_b(1), [_v(14), _v(11)]))),
      BasicBlock(_b(3), [_v(15)], [], Return(_v(15))),
    ], signature: signature),
    // It is too large to be a part of its two callers.
    MirFunction(const Declaration(library: 'test', name: 'more'), [
      BasicBlock(
        _b(0),
        [_v(0), _v(1)],
        [
          (_v(2), StaticCall(_element, [_v(0), _v(1)], signature: signature)),
        ],
        Return(_v(2)),
      ),
    ], signature: signature),
  ];
  final inliner = LeafInliner(
    {for (final body in bodies) body.declaration: body},
    roots: {_caller, bodies.last.declaration},
  );
  late MirFunction result;
  for (final body in bodies.take(2)) {
    result = inliner.inline(body, maxValues: 1000).optimize();
    result = inliner.inlineAgain(result, {}, maxValues: 1000).optimize();
    inliner.update(result);
  }
  return result;
}
