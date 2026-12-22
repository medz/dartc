part of '../mir.dart';

/// Ways into a loop or out of it that pass its header by.
extension HeaderCopies on MirFunction {
  /// This function where [entry], which only [header] leads to, has its own
  /// copy of what the header receives. All that [entry] dominates reads that.
  MirFunction withCopies(BlockId header, BlockId entry) {
    var next = valueLimit;
    final tree = dominators;
    final parameters = blockTable[header]!.parameters;
    final copies = {for (final p in parameters) p: ValueId(next++)};
    return withBlocks([
      for (final b in blocks)
        if (b.id == header)
          b.changed(
            end: b.end.mapEdges(
              (e) => e.block == entry ? Edge(entry, parameters) : e,
            ),
          )
        else if (tree.dominates(entry, b.id))
          b
              .reading((v) => copies[v] ?? v)
              .changed(parameters: b.id == entry ? copies.values : null)
        else
          b,
    ]);
  }

  /// Whether a block that [entry] leads to without passing [header] reads
  /// what [header] receives or defines.
  bool readsPast(BasicBlock<MirOp> header, BlockId entry) {
    final own = {
      ...header.parameters,
      for (final (v, _) in header.definitions) v,
    };
    final byId = blockTable;
    final seen = {header.id, entry}, pending = [entry];
    while (pending.isNotEmpty) {
      final b = byId[pending.removeLast()]!;
      if (b.definitions.any((d) => d.$2.inputs.any(own.contains)) ||
          b.end.inputs.any(own.contains)) {
        return true;
      }
      for (final Edge(:block) in b.end.edges) {
        if (seen.add(block)) pending.add(block);
      }
    }
    return false;
  }
}
