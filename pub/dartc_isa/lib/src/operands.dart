part of '../allocation.dart';

extension on RegisterAllocation {
  /// A single-use word load can disappear if the following operation
  /// reuses the other input's register. The scan still checks interference.
  void _memoryOperands(List<(ValueId, WordOp)> ops) {
    for (var i = 1; i < ops.length; i++) {
      if (ops[i - 1] case (final field, LoadWord(width: .word))
          when uses(field) == 1 && wordUpdate(ops, i - 1) == null) {
        final (out, op) = ops[i];
        if (otherThanInMemory(op, field) case final other?
            when !constants.containsKey(other)) {
          (_partners[out] ??= []).add(other);
          _inMemory[field] = other;
        }
      }
    }
  }
}

/// The operand of [op] that stays in a register if it reads [field], which is
/// just one of them, from memory.
ValueId? otherThanInMemory(WordOp op, ValueId field) => switch (op) {
  AddI64(:final left, :final right) ||
  MulI64(:final left, :final right) ||
  AndI64(:final left, :final right) ||
  OrI64(:final left, :final right) ||
  XorI64(:final left, :final right) ||
  BinaryF64(
    operation: .add || .multiply,
    :final left,
    :final right,
  ) when left == field => right,
  AddI64(:final left, :final right) ||
  MulI64(:final left, :final right) ||
  AndI64(:final left, :final right) ||
  OrI64(:final left, :final right) ||
  XorI64(:final left, :final right) ||
  SubI64(:final left, :final right) ||
  BinaryF64(
    :final left,
    :final right,
  ) when right == field && left != field => left,
  _ => null,
};

/// Moves each word that only arithmetic later in its block reads from memory
/// next to that, unless something between them may write. One that alone reads the
/// address which the operation before adds up stays with it.
LirFunction sinkOperands(LirFunction function) {
  // How often each value is read, up to twice, and which are constants.
  final uses = Uint8List(function.valueLimit);
  final constants = Uint8List(function.valueLimit);
  // For each word that its own block loads, the operand that stays in a
  // register where arithmetic reads that, or the block until there is one.
  final others = Int32List(function.valueLimit);
  for (final (i, b) in function.blocks.indexed) {
    for (final (id, op) in b.definitions) {
      if (op is ConstI64) constants[id.index] = 1;
      if (op case LoadWord(width: .word)) others[id.index] = -1 - i;
      for (final v in op.inputs) {
        if (uses[v.index] < 2) uses[v.index]++;
        if (others[v.index] == -1 - i) {
          others[v.index] = 1 + (otherThanInMemory(op, v)?.index ?? -1);
        }
      }
    }
    for (final v in b.end.inputs) {
      uses[v.index] = 2;
    }
  }

  bool sinks(List<(ValueId, WordOp)> ops, int i) {
    if (ops[i] case (final id, LoadWord(:final address, width: .word))
        when uses[id.index] == 1 && others[id.index] > 0) {
      return constants[others[id.index] - 1] == 0 &&
          (i == 0 ||
              ops[i - 1].$1 != address ||
              uses[address.index] > 1);
    }
    return false;
  }

  BasicBlock<WordOp> sink(BasicBlock<WordOp> block) {
    final ops = block.definitions;
    var first = 0;
    while (first < ops.length &&
        !(sinks(ops, first) &&
            (first + 1 == ops.length ||
                otherThanInMemory(ops[first + 1].$2, ops[first].$1) == null))) {
      first++;
    }
    return first == ops.length
        ? block
        : block.changed(definitions: _sunk(ops, (i) => sinks(ops, i)));
  }

  final blocks = [for (final b in function.blocks) sink(b)];
  for (final (i, b) in function.blocks.indexed) {
    if (!identical(blocks[i], b)) return function.withBlocks(blocks);
  }
  return function;
}

List<(ValueId, WordOp)> _sunk(
  List<(ValueId, WordOp)> ops,
  bool Function(int) sinks,
) {
  final waiting = <ValueId, WordOp>{};
  final ordered = <(ValueId, WordOp)>[];
  void flush() {
    waiting.forEach((id, op) => ordered.add((id, op)));
    waiting.clear();
  }

  for (final (i, (id, op)) in ops.indexed) {
    if (op.effects.writes.isNotEmpty || op.effects.collects) flush();
    if (sinks(i)) {
      waiting[id] = op;
      continue;
    }
    if (waiting.isNotEmpty) {
      for (final v in op.inputs) {
        if (waiting.remove(v) case final load?) ordered.add((v, load));
      }
    }
    ordered.add((id, op));
  }
  flush();
  return ordered;
}
