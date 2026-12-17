part of 'allocation.dart';

extension WordUpdates on RegisterAllocation {
  /// The subtraction immediately after a quotient is the remainder
  /// only for the original dividend and divisor in that order.
  ValueId? remainder(List<(ValueId, WordOp)> defs, int i) {
    if (i + 1 == defs.length) return null;
    final (id, op) = defs[i];
    final (result, next) = defs[i + 1];
    if (op is UnsignedDivideI64 &&
        next is SubProductI64 &&
        next.from == op.left &&
        next.left == id &&
        next.right == op.right) {
      return result;
    }
    return null;
  }

  /// A single use immediately consumes an address. Use the two input
  /// registers directly. Neither scratch register is then needed for
  /// the address, even if the stored value comes from a spill slot.
  (int, int)? byteAddress((ValueId, WordOp) def, (ValueId, WordOp) next) {
    final (id, op) = def;
    if (op is! AddI64 || uses(id) != 1) return null;
    final address = switch (next.$2) {
      LoadWord(width: .byte, offset: 0, :final address)
          when uses(next.$1) != 0 =>
        address,
      StoreWord(width: .byte, offset: 0, :final address) => address,
      _ => null,
    };
    if (address != id) return null;
    final base = locations[op.left], index = locations[op.right];
    if (base == null ||
        !base.isRegister ||
        index == null ||
        !index.isRegister ||
        doubles.contains(op.left) ||
        doubles.contains(op.right)) {
      return null;
    }
    return (base.register, index.register);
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
