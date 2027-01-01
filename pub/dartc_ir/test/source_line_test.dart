import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

const _b = BlockId.new, _v = ValueId.new;
const _outer = Declaration(library: 'test', name: 'outer');
const _callee = Declaration(library: 'test', name: 'callee');

void main() {
  test('a line that moves into another body keeps the way there', () {
    final moved = const SourceLine(2).movedInto(_callee, const SourceLine(7));
    expect(
      moved,
      const SourceLine(2, function: _callee, within: SourceLine(7)),
    );
    expect(
      moved.movedInto(_outer, const SourceLine(9)),
      const SourceLine(
        2,
        function: _callee,
        within: SourceLine(7, function: _outer, within: SourceLine(9)),
      ),
    );
  });

  test('a line for several places moves with all of them, each once', () {
    SourceLine at(int line) => SourceLine(line, function: _callee);
    final both = at(1).or(at(2)).or(at(1)).or(at(2).or(at(3)));
    expect(both, at(1));
    expect(both.others, [at(2), at(3)]);
    final nested = at(1).or(at(2).or(at(3))).others;
    expect(nested, [at(2), at(3)]);
    expect(nested.expand((line) => line.others), isEmpty);
    const call = SourceLine(7);
    final moved = both.movedInto(_outer, call);
    expect(moved.others, [
      at(2).movedInto(_outer, call),
      at(3).movedInto(_outer, call),
    ]);
    final many = [for (var i = 4; i < 9; i++) at(i)]
        .fold(both, (a, b) => a.or(b));
    expect(many.others, [at(2), at(3), at(4)]);
  });

  test('calls share their operation when packed and keep their lines', () {
    const written = SourceLine(7);
    const moved = SourceLine(2, function: _callee, within: written);
    final forms = PackedForms();
    final packed = forms.pack(
      MirFunction(_callee, [
        BasicBlock(_b(0), const [], [
          (_v(0), StaticCall(_callee, const [], line: written)),
          (_v(1), StaticCall(_callee, const [], line: moved)),
          (_v(2), StaticCall(_callee, const [])),
        ], Return(_v(2))),
      ]),
    );
    expect(forms.operations, hasLength(1));
    List<SourceLine?> lines() => [
      for (final (_, op)
          in packed.open(forms.operations).blocks.single.definitions)
        op.sourceLine,
    ];
    expect(lines(), [written, moved, null]);
  });
}
