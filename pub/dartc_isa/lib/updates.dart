part of 'allocation.dart';

extension WordUpdates on RegisterAllocation {
  /// No other operation sees the old word or the new value. The load
  /// and store use the same address, width and displacement.
  ({bool set, ValueId mask})? wordUpdate(List<(ValueId, WordOp)> defs, int i) {
    if (i + 2 >= defs.length) return null;
    final (old, load) = defs[i];
    final (result, op) = defs[i + 1];
    final (_, end) = defs[i + 2];
    if (load is! LoadWord ||
        end is! StoreWord ||
        load.width != .word ||
        end.width != .word ||
        load.address != end.address ||
        load.offset != end.offset ||
        result != end.value ||
        uses(result) != 1 ||
        uses(old) != 1) {
      return null;
    }
    if (op
        case OrI64(:final left, :final right) ||
            AndI64(:final left, :final right)
        when left == old) {
      return (set: op is OrI64, mask: right);
    }
    return null;
  }

  /// All three inputs coexist when the address is formed. Neither
  /// the address nor any loaded or computed value survives the store.
  ({int base, int index, bool words, int mask, bool set})? indexedUpdate(
    List<(ValueId, WordOp)> defs,
    int i,
  ) {
    if (i + 3 >= defs.length) return null;
    final (address, op) = defs[i];
    final ValueId from, offset;
    final bool words;
    switch (op) {
      case AddI64(:final left, :final right):
        from = left;
        offset = right;
        words = false;
      case SubProductI64(from: final base, :final left, :final right)
          when constants[right] == -8:
        from = base;
        offset = left;
        words = true;
      default:
        return null;
    }
    if (defs[i + 1].$2 case LoadWord(address: final a, offset: 0)
        when a == address && uses(a) == 2) {
      final update = wordUpdate(defs, i + 1);
      if (update == null) return null;
      final base = locations[from],
          index = locations[offset],
          mask = locations[update.mask];
      if (base != null &&
          base.isRegister &&
          index != null &&
          index.isRegister &&
          mask != null &&
          mask.isRegister &&
          !doubles.contains(from) &&
          !doubles.contains(offset) &&
          !doubles.contains(update.mask)) {
        return (
          base: base.register,
          index: index.register,
          words: words,
          mask: mask.register,
          set: update.set,
        );
      }
    }
    return null;
  }
}
