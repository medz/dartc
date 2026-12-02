import 'package:dartc_compiler/graph.dart';
import 'package:dartc_compiler/lir.dart';

/// Copies operands in dominance order while retaining the original block order.
LirFunction cloneRegionCandidate(LirFunction f) {
  final blocks = {
    for (final b in f.blocks) b: LirBlock(b.parameters.map((v) => v.type)),
  };
  final values = <LirValue, LirValue>{
    for (final b in f.blocks)
      for (final (i, p) in b.parameters.indexed) p: blocks[b]!.parameters[i],
  };
  LirValue use(LirValue v) => values[v]!;
  LirEdge edge(LirEdge e) => LirEdge(blocks[e.target]!, e.arguments.map(use));
  for (final b in reversePostorder(
    f.entry,
    (b) => b.terminator!.edges.map((e) => e.target),
  )) {
    final copy = blocks[b]!;
    for (final i in b.instructions) {
      values[i] = copy.add(rewriteOperands(i, use, values));
    }
    copy.end(rewriteEnd(b.terminator!, edge, use, values));
  }
  return LirFunction(
    f.name,
    f.signature,
    blocks.values,
    checksStack: f.checksStack,
    isEntered: f.isEntered,
    takesIsolate: f.takesIsolate,
  );
}
