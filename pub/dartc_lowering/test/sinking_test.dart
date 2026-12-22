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
    const other = (library: 'test', name: 'other');
    BlockId home({required bool looping}) {
      final body = MirFunction(
        (library: 'test', name: 'late'),
        [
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
        ],
      ).lower();
      return body.blocks
          .firstWhere((b) => b.definitions.any((d) => d.$2 is MulI64))
          .id;
    }

    expect(home(looping: false), b(1));
    expect(home(looping: true), b(0));
  });
}
