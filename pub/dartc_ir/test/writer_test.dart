import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

const _name = Declaration(library: 'test', name: 'body');

void main() {
  test('blocks can be named before they are written, in any order', () {
    final writer = MirWriter();
    final entry = writer.current = writer.block(1);
    final yes = writer.block(), join = writer.block(1);
    final one = writer.add(IntLiteral(1));
    final sum = writer.add(IntAdd(entry.parameters.single, one));
    entry.end = Branch(sum, Edge(yes.id), Edge(join.id, [one]));
    writer.current = join;
    join.end = Return(join.parameters.single);
    writer.current = yes;
    yes
      ..cold = true
      ..end = Jump(Edge(join.id, [writer.add(IntLiteral(2))]));

    final body = writer.finish(_name, const CallSignature());
    expect(body.declaration, _name);
    expect([for (final b in body.blocks) b.id], [entry.id, yes.id, join.id]);
    expect([for (final b in body.blocks) b.cold], [false, true, false]);
    expect({
      for (final b in body.blocks) ...b.parameters,
      for (final b in body.blocks)
        for (final (id, _) in b.definitions) id,
    }, hasLength(5));
    expect(body.blocks[1].definitions.single.$2, isA<IntLiteral>());
  });

  test('all that only a cold block leads to is cold', () {
    final writer = MirWriter();
    final entry = writer.current = writer.block();
    final cold = writer.block()..cold = true, after = writer.block();
    entry.end = Jump(Edge(cold.id));
    cold.end = Jump(Edge(after.id));
    after.end = Unreachable();
    final body = writer.finish(_name, const CallSignature());
    expect([for (final b in body.blocks) b.cold], [false, true, true]);
  });

  test('only the current block tells what gives a value', () {
    final writer = MirWriter();
    final entry = writer.current = writer.block(1);
    final next = writer.block();
    final value = writer.add(IntLiteral(3));
    writer.add(IntLiteral(4));
    expect((writer.operationOf(value)! as IntLiteral).value, 3);
    expect(writer.operationOf(entry.parameters.single), isNull);
    writer.current = next;
    expect(writer.operationOf(value), isNull);
  });
}
