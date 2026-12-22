part of '../dartc_lowering.dart';

/// A word load moves up to an earlier load from the next or previous word
/// of the same address, so a target can read both in one access. Only
/// other reads and register operations lie between them, and the address
/// is defined before the first load, so the moved load sees the same
/// memory and still precedes its uses.
List<BasicBlock<WordOp>> _adjacentLoads(List<BasicBlock<WordOp>> blocks) => [
  for (final b in blocks)
    BasicBlock(
      b.id,
      b.parameters,
      _pairLoads(b.definitions),
      b.end,
      cold: b.cold,
    ),
];

/// One pass: each load joins the earliest unpaired load before it from a
/// neighbouring word of the same address, and a store, call or atomic
/// access ends the stretch in which loads may pair.
List<(ValueId, WordOp)> _pairLoads(List<(ValueId, WordOp)> definitions) {
  final groups = <List<(ValueId, WordOp)>>[];
  final open = <(ValueId, int), List<int>>{};
  for (final d in definitions) {
    final op = d.$2;
    if (op is StoreWord ||
        op is InitializeWord ||
        op is TryLock32 ||
        op is ReleaseLock32 ||
        op is CallAddress ||
        op is CallDirect) {
      open.clear();
    }
    if (_wordAccess(op) case (final address, final offset)) {
      final below = open[(address, offset - 8)],
          above = open[(address, offset + 8)];
      final from =
          (below?.isEmpty ?? true) ||
              (above?.isNotEmpty ?? false) && above!.first < below!.first
          ? above
          : below;
      if (from != null && from.isNotEmpty) {
        groups[from.removeAt(0)].add(d);
        continue;
      }
      (open[(address, offset)] ??= []).add(groups.length);
    }
    groups.add([d]);
  }
  return [for (final group in groups) ...group];
}

(ValueId, int)? _wordAccess(WordOp op) => switch (op) {
  LoadWord(:final address, width: .word, :final offset) ||
  LoadReference(:final address, :final offset) => (address, offset),
  _ => null,
};
