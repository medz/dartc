import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

const _b = BlockId.new, _v = ValueId.new;

/// Two arms that do [yes] and [no] with an object and a condition, then join
/// and return the value passed or the object.
LirFunction _choose(
  List<(ValueId, MirOp)> yes,
  List<(ValueId, MirOp)> no, {
  List<ValueId> passed = const [],
  List<ValueId> other = const [],
  List<(ValueId, MirOp)> before = const [],
}) => MirFunction(
  (library: 'test', name: 'pick'),
  [
    BasicBlock(
      _b(0),
      [_v(0), _v(1)],
      before,
      Branch(_v(1), Edge(_b(1)), Edge(_b(2))),
    ),
    BasicBlock(_b(1), [], yes, Jump(Edge(_b(3), passed))),
    BasicBlock(_b(2), [], no, Jump(Edge(_b(3), other))),
    BasicBlock(
      _b(3),
      [for (final _ in passed) _v(9)],
      [],
      Return(_v(passed.isEmpty ? 0 : 9)),
    ),
  ],
  signature: const CallSignature(references: {0}),
).lower();

Iterable<WordOp> _ops(LirFunction f) =>
    f.blocks.expand((b) => b.definitions).map((d) => d.$2);

void main() {
  test('one load serves two fields of the same object', () {
    final f = _choose(
      [(_v(2), ReadField(_v(0), 1, reference: true))],
      [(_v(3), ReadField(_v(0), 2, reference: true))],
      passed: [_v(2)],
      other: [_v(3)],
    );
    expect(_ops(f).whereType<LoadReference>(), hasLength(1));
    expect(_ops(f).whereType<SelectI64>(), hasLength(1));
    expect(f.blocks.where((b) => b.end is Branch), isEmpty);
  });

  test('an object known to have both fields gives both words at once', () {
    final f = _choose(
      [(_v(2), ReadField(_v(0), 1, reference: true, size: 2))],
      [(_v(3), ReadField(_v(0), 0, reference: true, size: 1))],
      passed: [_v(2)],
      other: [_v(3)],
      before: [(_v(4), ReadField(_v(0), 0, reference: true, size: 2))],
    );
    // Nothing uses the word that the read before loads.
    expect(_ops(f).whereType<LoadReference>(), hasLength(2));
    expect(_ops(f).whereType<AddI64>(), isEmpty);
  });

  test('a word and a reference stay on their own paths', () {
    final f = _choose(
      [(_v(2), ReadField(_v(0), 1, reference: true))],
      [(_v(3), ReadField(_v(0), 2))],
      passed: [_v(2)],
      other: [_v(3)],
    );
    expect(f.blocks.where((b) => b.end is Branch), hasLength(1));
  });

  test('work that both arms start with is done once before them', () {
    List<(ValueId, MirOp)> arm(int id, int field) => [
      (_v(id), IntLiteral(7)),
      (_v(id + 1), WriteField(_v(0), field, _v(id))),
      (_v(id + 2), WriteField(_v(0), field, _v(1))),
    ];
    final f = _choose(arm(2, 1), arm(5, 1));
    expect(_ops(f).whereType<StoreWord>(), hasLength(2));
    final g = _choose(arm(2, 1), arm(5, 2));
    expect(_ops(g).whereType<StoreWord>(), hasLength(4));
    expect(
      _ops(g).whereType<ConstI64>().where((c) => c.bits == 7),
      hasLength(1),
    );
  });

  test('a call that one arm catches stays there', () {
    const called = (library: 'test', name: 'called');
    BasicBlock<MirOp> arm(int block, int call, Transfer end) =>
        BasicBlock(_b(block), [], [
          (_v(call), StaticCall(called, [_v(0)])),
        ], end);
    final f = MirFunction(
      (library: 'test', name: 'guard'),
      [
        BasicBlock(_b(0), [_v(0)], [], Branch(_v(0), Edge(_b(1)), Edge(_b(2)))),
        arm(1, 1, Return(_v(1))),
        arm(2, 2, Catch(_v(2), Edge(_b(3)), Edge(_b(4)))),
        BasicBlock(_b(3), [], [], Return(_v(0))),
        BasicBlock(_b(4), [], [(_v(3), IntLiteral(7))], Return(_v(3))),
      ],
    ).lower();
    expect(_ops(f).whereType<CallDirect>(), hasLength(2));
  });
}
