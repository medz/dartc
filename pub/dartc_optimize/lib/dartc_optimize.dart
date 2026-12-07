import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';

part 'src/leaf_calls.dart';

extension MirOptimization on MirFunction {
  /// This function with empty arms of conditionals bypassed, preserving the
  /// values sent to joins.
  MirFunction optimize() {
    final forwards = {
      for (final block in blocks)
        if (block.parameters.isEmpty && block.definitions.isEmpty)
          if (block.end case Jump(:final edge)) block.id: edge,
    };
    if (forwards.isEmpty) return this;
    Edge forward(Edge edge) => forwards[edge.block] ?? edge;
    final forwarded = <int, BasicBlock<MirOp>>{};
    for (final block in blocks) {
      final end = switch (block.end) {
        Branch(:final condition, :final yes, :final no) => Branch(
          condition,
          forward(yes),
          forward(no),
        ),
        Jump(:final edge) => Jump(forward(edge)),
        final Return end => end,
      };
      forwarded[block.id] = BasicBlock(
        block.id,
        block.parameters,
        block.definitions,
        end,
      );
    }
    final live = <int>{};
    final pending = [blocks.first.id];
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (!live.add(id)) continue;
      switch (forwarded[id]!.end) {
        case Branch(:final yes, :final no):
          pending.addAll([yes.block, no.block]);
        case Jump(:final edge):
          pending.add(edge.block);
        case Return():
          break;
      }
    }
    return MirFunction(declaration, [
      for (final block in forwarded.values)
        if (live.contains(block.id)) block,
    ]);
  }
}
