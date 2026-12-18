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

List<(ValueId, WordOp)> _pairLoads(List<(ValueId, WordOp)> definitions) {
  final ops = [...definitions];
  for (var i = 0; i + 2 < ops.length; i++) {
    final (address, offset) = _wordAccess(ops[i].$2) ?? (null, 0);
    if (address == null) continue;
    for (var j = i + 1; j < ops.length; j++) {
      final op = ops[j].$2;
      if (_wordAccess(op) case (final other, final at)
          when other == address && (at - offset).abs() == 8) {
        if (j > i + 1) ops.insert(i + 1, ops.removeAt(j));
        i++;
        break;
      }
      if (op is StoreWord ||
          op is InitializeWord ||
          op is CallAddress ||
          op is CallDirect) {
        break;
      }
    }
  }
  return ops;
}

(ValueId, int)? _wordAccess(WordOp op) => switch (op) {
  LoadWord(:final address, width: .word, :final offset) ||
  LoadReference(:final address, :final offset) => (address, offset),
  _ => null,
};
