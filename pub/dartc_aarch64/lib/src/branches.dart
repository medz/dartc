part of 'emitter.dart';

extension on FunctionEmitter {
  /// A block that only returns a constant, directly or through a block that
  /// returns its parameter, and that only the entry's branch on parameters
  /// reaches, returns before the frame is built. The guard tests the
  /// arguments where they arrive, and the entry's other successor follows
  /// the frame's setup. The block, the constant and that successor.
  ({BlockId exit, ValueId value, BlockId rest})? _earlyReturn() {
    if (!_framed && !_smallFrame) return null;
    final blocks = function.blocks, entry = blocks.first;
    final constants = _allocation.constants;
    final comparisons = _allocation.comparisons;
    if (entry.end case Branch(:final condition, :final yes, :final no)
        when yes.arguments.isEmpty &&
            no.arguments.isEmpty &&
            yes.block != no.block) {
      final parameters = function.parameters.toSet();
      final tested = switch (comparisons[condition]) {
        final comparison? => operandsOf(comparison),
        null => [condition],
      };
      final quiet = entry.definitions.every(
        (d) => constants.containsKey(d.$1) || comparisons.containsKey(d.$1),
      );
      if (!quiet ||
          !tested.every(
            (v) => parameters.contains(v) || constants.containsKey(v),
          )) {
        return null;
      }
      for (final (exit, rest) in [
        (yes.block, no.block),
        (no.block, yes.block),
      ]) {
        final block = blocks.firstWhere((b) => b.id == exit);
        final reached = blocks.where(
          (b) => b.end.edges.any((edge) => edge.block == exit),
        );
        final value = switch (block.end) {
          Return(:final value) => value,
          Jump(:final edge) => _passedOn(edge, blocks),
          Branch() => null,
        };
        if (exit != entry.id &&
            reached.length == 1 &&
            block.parameters.isEmpty &&
            block.definitions.every((d) => constants.containsKey(d.$1)) &&
            constants.containsKey(value)) {
          return (exit: exit, value: value!, rest: rest);
        }
      }
    }
    return null;
  }

  /// The argument [edge] passes to a block that only returns it.
  ValueId? _passedOn(Edge edge, List<BasicBlock<WordOp>> blocks) {
    final target = blocks.firstWhere((b) => b.id == edge.block);
    if ((target.definitions, target.end) case ([], Return(:final value))) {
      final i = target.parameters.indexOf(value);
      if (i >= 0) return edge.arguments[i];
    }
    return null;
  }

  /// Branches to the early return on the arguments as they arrive.
  void _guard(Branch end, BlockId rest) {
    _incoming = {
      for (final (parameter, register) in argumentRegisters(
        function.parameters,
        function.signature,
      ))
        parameter: register,
    };
    _branch(end.condition, end.yes, end.no, rest);
    _incoming = null;
  }

  /// What an equality with zero fused into a branch tests.
  ValueId? _zeroTested(ValueId condition) {
    final constants = _allocation.constants;
    return switch (_allocation.comparisons[condition]) {
      EqualI64(:final left, :final right) when constants[right] == 0 => left,
      EqualI64(:final left, :final right) when constants[left] == 0 => right,
      _ => null,
    };
  }

  /// A comparison with zero branches on the register, as does a condition
  /// that is not a comparison; any other comparison sets the flags.
  void _branch(ValueId condition, Edge yes, Edge no, BlockId? next) {
    final yesMoves = _edgeMoves(yes), noMoves = _edgeMoves(no);
    final zero = _zeroTested(condition);
    final holds = zero == null && _allocation.comparisons.containsKey(condition)
        ? _condition(condition)
        : null;
    final tested = holds == null ? _read(zero ?? condition, _left) : 0;
    int branchOn(bool expected, int distance) => holds == null
        ? branchIfZero(tested, distance, ifNonzero: expected != (zero != null))
        : branchIf(expected ? holds : holds.inverse, distance);
    void jumpIf(bool expected, Object label) {
      if (far) {
        _words.add(branchOn(!expected, 2));
        _jump(label);
      } else {
        _fixup(label, 19, (distance) => branchOn(expected, distance));
      }
    }

    if (yesMoves.isEmpty && noMoves.isEmpty && yes.block == next) {
      jumpIf(false, no.block.index);
      return;
    }
    final trampoline = yesMoves.isEmpty ? null : Object();
    jumpIf(true, trampoline ?? yes.block.index);
    _moveAll(noMoves);
    if (no.block != next || trampoline != null) _jump(no.block.index);
    if (trampoline == null) return;
    _labels[trampoline] = _words.length;
    _moveAll(yesMoves);
    if (yes.block != next) _jump(yes.block.index);
  }
}
