part of 'allocation.dart';

/// Groups of eight consecutive words with a constant difference.
typedef WordSeries = ({int base, int offset, int start, int step, int groups});

extension WordUpdates on RegisterAllocation {
  /// Only owner-local heap stores, with no intervening operation. A caller
  /// can use two volatile vector registers when no value uses that file.
  /// Even four full-width immediates leave the loop below 32 scalar stores.
  WordSeries? wordSeries(List<(ValueId, WordOp)> defs, int i) {
    if (i + 64 > defs.length) return null;
    final a = defs[i].$2, head = defs[i + 1].$2, b = defs[i + 2].$2;
    if (a is! ConstI64 ||
        b is! ConstI64 ||
        head is! StoreWord ||
        head.offset < 0 ||
        head.offset >= 4096 ||
        !references.contains(head.address) ||
        doubles.isNotEmpty) {
      return null;
    }
    final base = locations[head.address];
    if (base == null || !base.isRegister) return null;
    final start = a.bits, step = b.bits - start;
    var n = 0;
    for (var j = i; j + 1 < defs.length; j += 2) {
      final (value, literal) = defs[j];
      final store = defs[j + 1].$2;
      if (literal is! ConstI64 ||
          literal.bits != start + n * step ||
          store is! StoreWord ||
          store.address != head.address ||
          store.offset != head.offset + n * 8 ||
          store.width != .word ||
          store.value != value) {
        break;
      }
      n++;
    }
    if (n < 32) return null;
    return (
      base: base.register,
      offset: head.offset,
      start: start,
      step: step,
      groups: n ~/ 8,
    );
  }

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
