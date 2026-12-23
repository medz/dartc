import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:test/test.dart';

/// `while (n != 0) { n = n + large; object = n + 8; call?(); }`
LirFunction _loop({bool call = false}) {
  const v = ValueId.new, b = BlockId.new;
  const name = Declaration(library: 'test', name: 'loop');
  return LirFunction(name, [
    BasicBlock(b(0), [v(0)], [], Jump(Edge(b(1), [v(0)]))),
    BasicBlock(b(1), [v(1)], [], Branch(v(1), Edge(b(2)), Edge(b(3)))),
    BasicBlock(b(2), [], [
      (v(2), ConstI64(1 << 40)),
      (v(3), AddI64(v(1), v(2))),
      (v(5), ConstI64(8)),
      (v(6), ObjectAddress(v(3), v(5))),
      if (call) (v(4), CallDirect(name, [v(3)])),
    ], Jump(Edge(b(1), [v(3)]))),
    BasicBlock(b(3), [], [], Return(v(1))),
  ]);
}

void main() {
  bool costly(int bits, {required bool floating}) => bits == 1 << 40;

  test('a loop reads a costly constant from a register', () {
    final [entry, header, step, _] = holdConstants(_loop(), costly).blocks;
    final [_, held] = header.parameters;
    final (first, made) = entry.definitions.single;
    expect((made as ConstI64).bits, 1 << 40);
    expect((entry.end as Jump).edge.arguments, [ValueId(0), first]);
    expect((step.definitions[1].$2 as AddI64).right, held);
    expect(step.definitions.last.$2, isA<ObjectAddress>());
    expect((step.end as Jump).edge.arguments, [ValueId(3), held]);
  });
  test('a call leaves the constant where it is used', () {
    final f = _loop(call: true);
    expect(holdConstants(f, costly), same(f));
  });
}
