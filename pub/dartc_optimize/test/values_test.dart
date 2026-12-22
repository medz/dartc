import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _name = (library: 'test', name: 'numbers');
const _call = (library: 'test', name: 'other');

void main() {
  test('literals decide a sum, a comparison and its branch', () {
    final f = MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0)],
        [
          (v(1), IntLiteral(40)),
          (v(2), IntLiteral(2)),
          (v(3), IntAdd(v(0), v(1))),
          (v(4), IntAdd(v(3), v(2))),
          (v(5), IntLess(v(2), v(1))),
        ],
        Branch(v(5), Edge(b(1)), Edge(b(2))),
      ),
      BasicBlock(b(1), [], [], Return(v(4))),
      BasicBlock(b(2), [], [(v(6), StaticCall(_call, const []))], Return(v(6))),
    ]).optimize();
    final [(_, literal), (_, sum)] = f.blocks.single.definitions;
    expect((literal as IntLiteral).value, 42);
    expect((sum as IntAdd).left, v(0));
  });

  test('a test holds on the path it chose and only there', () {
    for (final (inside, branches) in [(true, 1), (false, 2)]) {
      // The second block repeats the test, on the path of the first or
      // after both paths have met.
      final f = MirFunction(_name, [
        BasicBlock(
          b(0),
          [v(0), v(1)],
          [(v(2), IntLess(v(0), v(1)))],
          Branch(v(2), Edge(b(1)), Edge(b(inside ? 3 : 2))),
        ),
        BasicBlock(b(1), [], [
          (v(3), StaticCall(_call, const [])),
        ], Jump(Edge(b(2)))),
        BasicBlock(b(2), [], [
          (v(4), IntLess(v(0), v(1))),
        ], Branch(v(4), Edge(b(4)), Edge(b(3)))),
        BasicBlock(b(3), [], [], Return(v(1))),
        BasicBlock(b(4), [], [], Return(v(0))),
      ]).optimize();
      expect(f.blocks.where((b) => b.end is Branch), hasLength(branches));
    }
  });
}

ValueId v(int i) => ValueId(i);
BlockId b(int i) => BlockId(i);
