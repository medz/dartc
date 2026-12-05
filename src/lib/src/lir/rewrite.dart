import 'block.dart';
import 'instruction.dart';
import 'value.dart';

/// Substitutes only where an operand has changed. Call sites retain their
/// source locations, including an outer inlined call.
LirInstruction rewriteOperands(
  LirInstruction old,
  LirValue Function(LirValue) use,
  Map<LirValue, LirValue> renamed,
) {
  if (renamed.isEmpty || !old.inputs.any(renamed.containsKey)) return old;
  LirValue? optional(LirValue? value) => value == null ? null : use(value);
  return switch (old) {
    IntBinary(:final op, :final left, :final right) => IntBinary(
      op,
      use(left),
      use(right),
    ),
    FloatBinary(:final op, :final left, :final right) => FloatBinary(
      op,
      use(left),
      use(right),
    ),
    TrailingZeros(:final operand) => TrailingZeros(use(operand)),
    FloatUnary(:final op, :final operand) => FloatUnary(op, use(operand)),
    Compare(:final relation, :final left, :final right) => Compare(
      relation,
      use(left),
      use(right),
    ),
    Convert(:final op, :final operand) => Convert(op, use(operand)),
    PtrAdd(:final base, :final offset) => PtrAdd(use(base), use(offset)),
    Load(:final width, :final base, :final index, :final offset) => Load(
      width,
      use(base),
      index: optional(index),
      offset: offset,
    ),
    Packed(
      :final op,
      :final output,
      :final left,
      :final right,
      :final offset,
    ) =>
      Packed(op, use(output), use(left), use(right), offset),
    Store(
      :final width,
      :final base,
      :final index,
      :final offset,
      :final value,
    ) =>
      Store(
        width,
        use(base),
        use(value),
        index: optional(index),
        offset: offset,
      ),
    Resume(:final frame, :final code, :final exception, :final trace) => Resume(
      use(frame),
      use(code),
      use(exception),
      use(trace),
    ),
    Call(:final symbol, :final signature, :final arguments) => Call(
      symbol,
      signature,
      arguments.map(use),
    )..place = old.place,
    CallIndirect(:final address, :final signature, :final arguments) =>
      CallIndirect(use(address), signature, arguments.map(use))
        ..place = old.place,
    Alloc(:final size) => Alloc(use(size))..place = old.place,
    ConstInt() ||
    ConstFloat() ||
    ConstNull() ||
    SymbolAddress() ||
    StaticObject() ||
    FrameAddress() => old,
  };
}

/// Copies a terminator's data and control edges without folding a branch.
LirTerminator rewriteEnd(
  LirTerminator end,
  LirEdge Function(LirEdge) edge,
  LirValue Function(LirValue) use,
  Map<LirValue, LirValue> renamed,
) => switch (end) {
  Jump(edge: final old) => Jump(edge(old)),
  Branch(:final condition, :final ifTrue, :final ifFalse) => Branch(
    use(condition),
    edge(ifTrue),
    edge(ifFalse),
  ),
  Return(:final value?) => Return(use(value)),
  Throw(:final exception, :final trace) => Throw(use(exception), use(trace)),
  Invoke(:final call, :final onReturn, :final onThrow) => Invoke(
    rewriteOperands(call, use, renamed) as LirCall,
    edge(onReturn),
    edge(onThrow),
  ),
  _ => end,
};
