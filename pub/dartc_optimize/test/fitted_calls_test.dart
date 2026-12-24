import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _choose = Declaration(library: 'test', name: 'choose');
const _main = Declaration(library: 'test', name: 'main');
const _v = ValueId.new, _b = BlockId.new;

/// `choose(x, n)` is `x` where `n` is 0, and else `x + n + n`.
final _callee = MirFunction(_choose, [
  BasicBlock(
    _b(0),
    [_v(0), _v(1)],
    [(_v(2), IntLiteral(0)), (_v(3), WordEquals(_v(1), _v(2)))],
    Branch(_v(3), Edge(_b(1)), Edge(_b(2))),
  ),
  BasicBlock(_b(1), [], [], Return(_v(0))),
  BasicBlock(_b(2), [], [
    (_v(4), IntAdd(_v(0), _v(1))),
    (_v(5), IntAdd(_v(4), _v(1))),
  ], Return(_v(5))),
]);

/// The calls that are left where a function calls `choose` twice, with [n] or
/// with a value that it does not know.
int _calls(int? n) {
  final caller = MirFunction(_main, [
    BasicBlock(
      _b(0),
      [_v(0), _v(1)],
      [
        (_v(2), n == null ? IntAdd(_v(1), _v(1)) : IntLiteral(n)),
        (_v(3), StaticCall(_choose, [_v(0), _v(2)])),
        (_v(4), StaticCall(_choose, [_v(3), _v(2)])),
        (_v(5), IntAdd(_v(3), _v(4))),
      ],
      Return(_v(5)),
    ),
  ]);
  final inlined = LeafInliner({_choose: _callee, _main: caller})
      .inline(caller, maxValues: 100);
  return inlined.operations.values.whereType<StaticCall>().length;
}

void main() {
  test('a callee that literals leave small is inlined', () {
    expect(_calls(0), 0);
    expect(_calls(5), 0);
  });

  test('a callee stays a call where no literal is passed', () {
    expect(_calls(null), 2);
  });
}
