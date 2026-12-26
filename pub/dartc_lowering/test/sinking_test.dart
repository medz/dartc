import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

/// A sum is computed where all of its uses need it, but in no loop that it
/// comes before.
void main() {
  test('a sum moves to the path that needs it and into no loop', () {
    const v = ValueId.new, b = BlockId.new;
    const other = Declaration(library: 'test', name: 'other');
    BlockId home({required bool looping}) {
      final body = MirFunction(Declaration(library: 'test', name: 'late'), [
        BasicBlock(
          b(0),
          [v(0)],
          [(v(1), IntLiteral(5)), (v(2), IntMultiply(v(0), v(1)))],
          Branch(v(0), Edge(b(1)), Edge(b(2))),
        ),
        BasicBlock(b(1), const [], [
          (v(3), StaticCall(other, [v(2)])),
        ], looping ? Branch(v(3), Edge(b(1)), Edge(b(2))) : Jump(Edge(b(2)))),
        BasicBlock(b(2), const [], const [], Return(v(0))),
      ]).lower();
      return body.blocks
          .firstWhere((b) => b.definitions.any((d) => d.$2 is MulI64))
          .id;
    }

    expect(home(looping: false), b(1));
    expect(home(looping: true), b(0));
  });

  test('what only a second loop needs is computed between the two', () {
    const v = ValueId.new, b = BlockId.new;
    final body = MirFunction(Declaration(library: 'test', name: 'two'), [
      BasicBlock(b(0), [v(0)], const [], Jump(Edge(b(1), [v(0)]))),
      BasicBlock(
        b(1),
        [v(1)],
        [
          (v(2), IntLiteral(5)),
          (v(3), IntMultiply(v(1), v(2))),
          (v(4), IntAdd(v(1), v(2))),
        ],
        Branch(v(4), Edge(b(1), [v(4)]), Edge(b(2), [v(0)])),
      ),
      BasicBlock(
        b(2),
        [v(5)],
        [(v(6), IntSubtract(v(5), v(3)))],
        Branch(v(6), Edge(b(2), [v(6)]), Edge(b(3))),
      ),
      BasicBlock(b(3), const [], const [], Return(v(0))),
    ]).lower();
    final loops = Dominators(body.blocks).loops.values;
    final home = body.blocks.firstWhere(
      (b) => b.definitions.any((d) => d.$2 is MulI64),
    );
    expect(loops, hasLength(2));
    expect(loops.any((loop) => loop.contains(home.id)), isFalse);
  });

  test('words that move stand before what reads them first', _together);

  test('a word that moves stands before a call and all it returns', _lanes);

  test('a counter grows after its last read, and stores stand together', _late);
}

/// One word is only read by another that moves with it.
void _together() {
  const v = ValueId.new, b = BlockId.new;
  const other = Declaration(library: 'test', name: 'other');
  final body = MirFunction(Declaration(library: 'test', name: 'several'), [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), IntLiteral(5)),
        (v(2), IntMultiply(v(0), v(1))),
        (v(3), IntSubtract(v(2), v(0))),
        (v(4), IntXor(v(0), v(1))),
      ],
      Branch(v(0), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), const [], [
      (v(5), StaticCall(other, [v(4)])),
      (v(6), StaticCall(other, [v(3)])),
    ], Jump(Edge(b(2)))),
    BasicBlock(b(2), const [], const [], Return(v(0))),
  ]).lower();
  final target = body.blocks.firstWhere((block) => block.id == b(1));
  expect(
    [
      for (final (_, op) in target.definitions)
        if (op is! ConstI64) op.runtimeType,
    ],
    [XorI64, CallDirect, MulI64, SubI64, CallDirect],
  );
}

/// Only the handler of what the call throws reads the word.
void _lanes() {
  const v = ValueId.new, b = BlockId.new;
  const other = Declaration(library: 'test', name: 'other');
  final body = MirFunction(Declaration(library: 'test', name: 'caught'), [
    BasicBlock(
      b(0),
      [v(0)],
      [(v(1), IntLiteral(5)), (v(2), IntMultiply(v(0), v(1)))],
      Branch(v(0), Edge(b(1)), Edge(b(2), [v(0)])),
    ),
    BasicBlock(b(1), const [], [
      (
        v(3),
        StaticCall(
          other,
          const [],
          signature: .lanes(const [], const [.word, .word]),
        ),
      ),
    ], Catch(v(3), Edge(b(3)), Edge(b(2), [v(2)]))),
    BasicBlock(b(2), [v(4)], const [], Return(v(4))),
    BasicBlock(b(3), const [], [
      (v(5), ProjectRecord(v(3), 1)),
    ], Jump(Edge(b(2), [v(5)]))),
  ]).lower();
  final caller = body.blocks.firstWhere((block) => block.end is Catch);
  expect(
    [
      for (final (_, op) in caller.definitions)
        if (op is! ConstI64) op.runtimeType,
    ],
    [MulI64, CallDirect, ResultLane],
  );
}

void _late() {
  const v = ValueId.new, b = BlockId.new;
  final body = MirFunction(Declaration(library: 'test', name: 'fill'), [
    BasicBlock(b(0), [v(0), v(1)], const [], Jump(Edge(b(1), [v(1)]))),
    BasicBlock(
      b(1),
      [v(2)],
      [
        (v(3), IntLiteral(1)),
        (v(4), IntSubtract(v(2), v(3))),
        (v(5), WriteField(v(0), 0, v(2))),
        (v(6), IntMultiply(v(2), v(1))),
        (v(7), WriteField(v(0), 1, v(6))),
      ],
      Branch(v(4), Edge(b(1), [v(4)]), Edge(b(2))),
    ),
    BasicBlock(b(2), const [], const [], Return(v(0))),
  ], signature: const CallSignature(references: {0})).lower();
  final loop = body.blocks.firstWhere(
    (b) => b.definitions.any((d) => d.$2 is StoreWord),
  );
  final ops = [
    for (final (_, op) in loop.definitions)
      if (op is SubI64 || op is MulI64 || op is StoreWord) op.runtimeType,
  ];
  expect(ops, [MulI64, StoreWord, StoreWord, SubI64]);
}
