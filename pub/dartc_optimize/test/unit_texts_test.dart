import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

void main() {
  test('compare the units of texts that nothing else reads', () {
    final (ops, kept) = _compare(ConstantReference('o', text: 'o'));
    expect(ops.whereType<WordEquals>(), hasLength(1));
    expect(ops.whereType<StaticCall>(), isEmpty);
    expect(kept, isFalse);
  });
  test('compare two texts of one unit', () {
    final (ops, _) = _compare(null);
    expect(ops.whereType<WordEquals>(), hasLength(1));
    expect(ops.whereType<StaticCall>(), isEmpty);
  });
  test('keep a text that something else reads', () {
    final (ops, kept) = _compare(
      ConstantReference('o', text: 'o'),
      returned: true,
    );
    expect(ops.whereType<WordEquals>(), hasLength(1));
    expect(kept, isTrue);
  });
  test('call for a constant of two units', () {
    final (ops, _) = _compare(ConstantReference('oo', text: 'oo'));
    expect(ops.whereType<WordEquals>(), isEmpty);
    expect(ops.whereType<StaticCall>().map((c) => c.target), [
      unitText,
      textEquals,
    ]);
  });
}

/// `text(unit) == other`, or `text(unit) == text(second)` without [other],
/// after optimization, and whether the first text is still made.
(List<MirOp>, bool) _compare(MirOp? other, {bool returned = false}) {
  const v = ValueId.new, b = BlockId.new;
  const reference = CallSignature(returnsReference: true);
  final body = MirFunction(const Declaration(library: 'test', name: 'equal'), [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [
        (v(2), StaticCall(unitText, [v(0)], signature: reference)),
        (v(3), other ?? StaticCall(unitText, [v(1)], signature: reference)),
        (
          v(4),
          StaticCall(textEquals, [
            v(2),
            v(3),
          ], signature: const CallSignature(references: {0, 1})),
        ),
        if (returned) (v(5), StaticCall(consoleLine, [v(2)])),
      ],
      Return(v(4)),
    ),
  ]);
  final ops = body.optimize().blocks.expand((b) => b.definitions).toList();
  return ([for (final (_, op) in ops) op], ops.any((d) => d.$1 == v(2)));
}
