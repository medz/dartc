import 'package:dartc_compiler/hir.dart';

/// The blocks of [order], which is in reverse postorder, after which only throws
/// come. Blocks that [throws] also end in throws.
Set<HirBlock> coldBlocks(
  List<HirBlock> order, [
  bool Function(HirBlock block)? throws,
]) {
  Set<HirBlock>? cold;
  for (var i = order.length - 1; i >= 0; i--) {
    final block = order[i];
    final end = block.terminator!, edges = end.edges;
    final isEnd =
        end is HirThrow ||
        end is HirUnreachable ||
        (throws?.call(block) ?? false);
    if (isEnd ||
        cold != null &&
            edges.isNotEmpty &&
            edges.every((e) => cold!.contains(e.target))) {
      (cold ??= {}).add(block);
    }
  }
  return cold ?? const {};
}
