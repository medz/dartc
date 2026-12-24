part of '../allocation.dart';

enum MaskOperation() {
  and,
  or,
  xor,
}

typedef IndexedUpdate = ({
  int base,
  int index,
  bool words,
  int mask,
  MaskOperation operation,
});

/// A data symbol can share a base register only if every use absorbs
/// its displacement. Passing even one address as a value needs the
/// actual pointer, including when the store uses it twice. With [pays] a
/// base is shared only if that holds of its displacement and of the offsets
/// of all its accesses.
Map<ValueId, int> directBases(
  LirFunction function,
  int? Function(String) resolve,
  bool Function(int, AccessWidth) fits, {
  bool acquireDisplacement = false,
  bool Function(int, List<int>)? pays,
}) {
  final bases = {
    for (final block in function.blocks)
      for (final (id, op) in block.definitions)
        if (op is DataAddress) id: ?resolve(op.symbol),
  };
  final offsets = <ValueId, List<int>>{};
  for (final block in function.blocks) {
    if (bases.isEmpty) break;
    for (final (_, op) in block.definitions) {
      final access = switch (op) {
        // LDAR needs an exact register address. An x64 acquire can
        // absorb a RIP-relative displacement in the same instruction.
        LoadAcquire32(:final address) when acquireDisplacement => (
          address,
          0,
          AccessWidth.word32,
        ),
        LoadWord(:final address, :final offset, :final width) => (
          address,
          offset,
          width,
        ),
        LoadReference(:final address, :final offset) => (
          address,
          offset,
          AccessWidth.word,
        ),
        StoreWord(:final address, :final value, :final offset, :final width)
            when value != address =>
          (address, offset, width),
        _ => null,
      };
      for (final input in op.inputs) {
        final delta = bases[input];
        if (delta == null) continue;
        if (access == null ||
            input != access.$1 ||
            !fits(delta + access.$2, access.$3)) {
          bases.remove(input);
        } else if (pays != null) {
          (offsets[input] ??= []).add(access.$2);
        }
      }
    }
    for (final value in block.end.inputs) {
      bases.remove(value);
    }
  }
  if (pays != null) {
    bases.removeWhere((id, delta) => !pays(delta, offsets[id] ?? const []));
  }
  return bases;
}

extension WordUpdates on RegisterAllocation {
  int offsetOf(ValueId base, int offset) => (displacements[base] ?? 0) + offset;

  /// Can an instruction overwrite an input when producing its result?
  /// Live intervals include back edges. A fixed register such as the
  /// isolate base does not belong to the allocatable word bank.
  bool consumesWord(ValueId input, ValueId result) {
    final at = locations[input]!;
    return at.isRegister &&
        registers.words.contains(at.register) &&
        _last[input.index] < _first[result.index];
  }

  /// Whether no other value than its inputs is in [register] when [result] is
  /// made, and none that is needed after that.
  bool isFreeAt(int register, ValueId result) =>
      !(_holders[register] ?? const <ValueId>[]).any(
        (v) => v != result && _meet(v, result),
      );

  /// The operations of [defs] after [i] that need an instruction.
  List<(ValueId, WordOp)> neededAfter(List<(ValueId, WordOp)> defs, int i) => [
    for (final (id, op) in defs.skip(i + 1))
      if (needed(id, op)) (id, op),
  ];

  /// The operations from [i] on that make 2n+1 and end their block with a test
  /// that half of it is still n. An addition that sets the flags tells that
  /// too, as the sum loses its sign otherwise. Gives n and the sum.
  ({ValueId word, ValueId tagged})? taggedInteger(
    List<(ValueId, WordOp)> defs,
    int i,
    Transfer end,
  ) {
    final (twice, first) = defs[i];
    if (end is! Branch ||
        first is! AddI64 ||
        first.left != first.right ||
        uses(twice) != 1 ||
        constants.containsKey(first.left)) {
      return null;
    }
    final word = first.left;
    if (neededAfter(defs, i)
        case [
          (final tagged, AddI64(:final left, :final right)),
          (final half, ShiftRightI64(:final value, bits: 1, signed: true)),
        ]
        when left == twice &&
            constants[right] == 1 &&
            value == tagged &&
            uses(half) == 1) {
      if (comparisons[end.condition] case EqualI64(:final left, :final right)
          when left == half && right == word || left == word && right == half) {
        return (word: word, tagged: tagged);
      }
    }
    return null;
  }

  /// Comparing a canonical boolean with zero negates it. With a single
  /// consumer the emitter can invert the condition before producing the bit.
  bool negates(ValueId bit, WordOp op) =>
      op is EqualI64 &&
      (op.left == bit && constants[op.right] == 0 ||
          op.right == bit && constants[op.left] == 0);

  /// The subtraction immediately after a quotient is the remainder
  /// only for the original dividend and divisor in that order.
  ValueId? remainder(List<(ValueId, WordOp)> defs, int i) {
    if (i + 1 == defs.length) return null;
    final (id, op) = defs[i];
    final (result, next) = defs[i + 1];
    if (op is DivideI64 &&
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
  ({int base, int index, int bytes, int offset})? indexedAccess(
    (ValueId, WordOp) def,
    (ValueId, WordOp) next,
  ) {
    final (id, op) = def;
    if (op is! AddI64 || uses(id) != 1) return null;
    final (address, bytes, offset) = switch (next.$2) {
      LoadWord(:final address, :final width, :final offset)
          when uses(next.$1) != 0 =>
        (address, width.bytes, offset),
      LoadReference(:final address, :final offset) when uses(next.$1) != 0 => (
        address,
        8,
        offset,
      ),
      LoadLanes(:final address, :final offset) ||
      StoreLanes(:final address, :final offset) => (address, 16, offset),
      StoreWord(:final address, :final width, :final offset) => (
        address,
        width.bytes,
        offset,
      ),
      _ => (null, 0, 0),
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
    return (
      base: base.register,
      index: index.register,
      bytes: bytes,
      offset: offset,
    );
  }

  /// No other operation sees the old word or the new value. The load
  /// and store use the same address, width and displacement.
  ({MaskOperation operation, ValueId mask})? wordUpdate(
    List<(ValueId, WordOp)> defs,
    int i,
  ) {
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
    return switch (op) {
      OrI64(:final left, :final right) when left == old => (
        operation: MaskOperation.or,
        mask: right,
      ),
      AndI64(:final left, :final right) when left == old => (
        operation: MaskOperation.and,
        mask: right,
      ),
      XorI64(:final left, :final right) when left == old => (
        operation: MaskOperation.xor,
        mask: right,
      ),
      _ => null,
    };
  }

  /// All three inputs coexist when the address is formed. Neither
  /// the address nor any loaded or computed value survives the store.
  IndexedUpdate? indexedUpdate(List<(ValueId, WordOp)> defs, int i) {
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
          operation: update.operation,
        );
      }
    }
    return null;
  }
}
