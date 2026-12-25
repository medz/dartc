import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

const _b = BlockId.new, _v = ValueId.new;
const _calls = Declaration(library: 'test', name: 'calls');

void main() {
  test('an object of one arm is empty where no arm has made it yet', () {
    expect(_blocksOfSpace(joined: true), [_b(0)]);
    // Nothing outside the arm that makes it can use this one.
    expect(_blocksOfSpace(joined: false), [_b(1)]);
  });

  test('an object is empty before a call whose throw leads to its use', () {
    final block = _loopWithCatch().blocks.firstWhere(
      (b) => b.definitions.any((d) => d.$2 is StackSpace),
    );
    expect(block.end, isA<Catch>());
    expect(block.definitions.last.$1, (block.end as Catch).call);
    expect(block.definitions.map((d) => d.$2), contains(isA<StoreWord>()));
  });
}

/// A loop that begins with a call whose throw it catches. Whether that throws
/// or not, one of two arms then makes an object for the call at the end.
LirFunction _loopWithCatch() => MirFunction(
  Declaration(library: 'test', name: 'repeat'),
  [
    BasicBlock(_b(0), [_v(0), _v(1)], [], Jump(Edge(_b(1)))),
    BasicBlock(_b(1), [], [
      (_v(2), StaticCall(_calls, [_v(1)])),
    ], Catch(_v(2), Edge(_b(2)), Edge(_b(3)))),
    BasicBlock(_b(2), [], [], Jump(Edge(_b(4)))),
    BasicBlock(_b(3), [], [], Jump(Edge(_b(4)))),
    BasicBlock(_b(4), [], [], Branch(_v(0), Edge(_b(5)), Edge(_b(6), [_v(1)]))),
    BasicBlock(_b(5), [], [
      (_v(3), NewInstance(4, 1, traced: [0])),
      (_v(4), WriteField(_v(3), 0, _v(1), reference: true)),
    ], Jump(Edge(_b(6), [_v(3)]))),
    BasicBlock(
      _b(6),
      [_v(5)],
      [
        (_v(6), StaticCall(_calls, [_v(5)])),
      ],
      Branch(_v(6), Edge(_b(1)), Edge(_b(7))),
    ),
    BasicBlock(_b(7), [], [], Return(_v(6))),
  ],
  signature: const CallSignature(references: {1}),
).lower(heapCalls: (collecting: {_calls}, retainingNothing: {}));

/// The blocks with the storage of an object that one of two arms makes and
/// perhaps passes on, before a call that can collect. The storage has to be
/// cleared where a path to that call skips the object.
List<BlockId> _blocksOfSpace({required bool joined}) {
  final body = MirFunction(
    Declaration(library: 'test', name: 'make'),
    [
      BasicBlock(
        _b(0),
        [_v(0), _v(1)],
        [],
        Branch(_v(0), Edge(_b(1)), Edge(_b(2))),
      ),
      BasicBlock(_b(1), [], [
        (_v(2), NewInstance(4, 1, traced: [0])),
        (_v(3), WriteField(_v(2), 0, _v(1), reference: true)),
      ], Jump(Edge(_b(3), [joined ? _v(2) : _v(1)]))),
      BasicBlock(_b(2), [], [], Jump(Edge(_b(3), [_v(1)]))),
      BasicBlock(
        _b(3),
        [_v(4)],
        [
          (_v(5), StaticCall(_calls, [_v(4)])),
        ],
        Return(_v(5)),
      ),
    ],
    signature: const CallSignature(references: {1}),
  ).lower(heapCalls: (collecting: {_calls}, retainingNothing: {}));
  final homes = [
    for (final b in body.blocks)
      if (b.definitions.any((d) => d.$2 is StackSpace)) b,
  ];
  if (joined) {
    final StackSpace(:traced) = homes.single.definitions
        .map((d) => d.$2)
        .whereType<StackSpace>()
        .single;
    expect(
      homes.single.definitions
          .map((d) => d.$2)
          .whereType<StoreWord>()
          .map((store) => store.offset),
      traced,
    );
  }
  return [for (final b in homes) b.id];
}
