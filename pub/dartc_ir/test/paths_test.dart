import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

void main() {
  test('dominators stay as long as the same paths lead through a body', () {
    final writer = MirWriter();
    final entry = writer.current = writer.block(1);
    final yes = writer.block(), no = writer.block(), join = writer.block();
    entry.end = Branch(entry.parameters.single, Edge(yes.id), Edge(no.id));
    yes.end = Jump(Edge(join.id));
    no.end = Jump(Edge(join.id));
    join.end = Unreachable();
    final body = writer.finish(
      const Declaration(library: 'test', name: 'body'),
      const CallSignature(),
    );
    final known = body.dominators;
    expect(known.dominates(yes.id, join.id), isFalse);

    MirFunction changed({Transfer? end}) => body.withBlocks([
      body.blocks.first.changed(
        definitions: [(ValueId(body.valueLimit), IntLiteral(1))],
        end: end,
      ),
      ...body.blocks.skip(1),
    ]);
    expect(changed().dominators, same(known));
    final straight = changed(end: Jump(Edge(yes.id)));
    expect(straight.dominators.dominates(yes.id, join.id), isTrue);
  });
}
