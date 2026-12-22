part of '../mir.dart';

/// Ways into a loop or out of it that pass its header by.
extension HeaderCopies on MirFunction {
  /// This function where [entry], which only [header] leads to, has its own
  /// copy of what the header receives. All that [entry] dominates reads that.
  MirFunction withCopies(BlockId header, BlockId entry) {
    final changed = copiesFor(
      header,
      entry,
      valueLimit,
      (id) => blockTable[id]!,
    );
    return withBlocks([for (final b in blocks) changed[b.id] ?? b]);
  }

  /// The blocks that [withCopies] changes, made from what [current] has for
  /// them. The copies have the numbers from [first] on.
  Map<BlockId, BasicBlock<MirOp>> copiesFor(
    BlockId header,
    BlockId entry,
    int first,
    BasicBlock<MirOp> Function(BlockId) current,
  ) {
    final test = current(header);
    final copies = {
      for (final (i, p) in test.parameters.indexed) p: ValueId(first + i),
    };
    return {
      header: test.changed(
        end: test.end.mapEdges(
          (e) => e.block == entry ? Edge(entry, test.parameters) : e,
        ),
      ),
      for (final id in dominators.dominated(entry))
        id: current(id)
            .reading((v) => copies[v] ?? v)
            .changed(parameters: id == entry ? copies.values : null),
    };
  }

  /// Whether a block that [entry] leads to without passing [header] reads
  /// what [header] receives or defines. If [copied], the blocks that [entry]
  /// dominates are to have copies of what [header] receives.
  bool readsPast(
    BasicBlock<MirOp> header,
    BlockId entry, {
    bool copied = false,
  }) {
    final tree = dominators;
    final reading = {
      for (final p in header.parameters)
        ...?readers[p]?.where((b) => !copied || !tree.dominates(entry, b)),
      for (final (v, _) in header.definitions) ...?readers[v],
    }..remove(header.id);
    if (reading.isEmpty) return false;
    final seen = {header.id, entry}, pending = [entry];
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (reading.contains(id)) return true;
      // Only a way through [header] leads back to what it dominates.
      for (final Edge(:block) in blockTable[id]!.end.edges) {
        if (tree.dominates(header.id, block) && seen.add(block)) {
          pending.add(block);
        }
      }
    }
    return false;
  }
}
