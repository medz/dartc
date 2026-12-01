import 'package:dartc_compiler/graph.dart';

import 'block.dart';
import 'evaluate.dart';
import 'instruction.dart';
import 'memory.dart';
import 'module.dart';
import 'value.dart';

/// Simplifies the freshly lowered [function]. [stable] contains the symbols
/// that are read-only or private to the current isolate.
LirFunction foldFunction(LirFunction function, Set<String> stable) {
  final order = reversePostorder(function.entry, _successors);
  final before = <LirBlock, List<LirBlock>>{};
  for (final block in order) {
    for (final child in _successors(block)) {
      (before[child] ??= []).add(block);
    }
  }
  final loads = <LirBlock, Map<(String, Width, int, LirValue?), Load>>{};
  final renamed = <LirValue, LirValue>{};
  LirValue use(LirValue value) => renamed[value] ?? value;
  for (final block in order) {
    final prior = before[block];
    final available = prior != null && prior.length == 1
        ? {...?loads[prior.single]}
        : <(String, Width, int, LirValue?), Load>{};
    final result = <LirInstruction>[];
    for (final old in block.instructions) {
      final next = _operands(old, use, renamed);
      final folded = _constant(next);
      if (folded case Load(
        :final base,
        :final width,
        :final offset,
        :final index,
      )) {
        final symbol = switch (base) {
          StaticObject(:final symbol) || SymbolAddress(:final symbol) => symbol,
          _ => null,
        };
        if (symbol != null && stable.contains(symbol)) {
          final key = (symbol, width, offset, index);
          final previous = available[key];
          if (previous != null) {
            renamed[old] = previous;
            continue;
          }
          available[key] = folded;
        }
      } else if (folded is LirCall || folded is Store || folded is Packed) {
        available.clear();
      }
      if (!identical(folded, old)) renamed[old] = folded;
      result.add(folded);
    }
    block.instructions.replaceRange(0, block.instructions.length, result);
    LirEdge edge(LirEdge edge) => edge.arguments.any(renamed.containsKey)
        ? LirEdge(edge.target, edge.arguments.map(use))
        : edge;
    block.terminator = _end(block.terminator!, edge, use, renamed);
    if (block.terminator is! Invoke && available.isNotEmpty) {
      loads[block] = available;
    }
  }
  final reachable = reversePostorder(function.entry, _successors);
  _removeUnused(reachable);
  _thread(reachable);
  final kept = reversePostorder(function.entry, _successors).toSet();
  return LirFunction(
    function.name,
    function.signature,
    function.blocks.where(kept.contains),
    checksStack: function.checksStack,
    isEntered: function.isEntered,
    takesIsolate: function.takesIsolate,
  );
}

Iterable<LirBlock> _successors(LirBlock block) =>
    block.terminator!.edges.map((e) => e.target);

LirInstruction _constant(LirInstruction instruction) {
  switch (instruction) {
    case IntBinary(
      :final op,
      left: ConstInt(value: final a),
      right: ConstInt(value: final b),
    ):
      try {
        return ConstInt(evaluateInt(op, a, b));
      } on LirFault {
        return instruction;
      }
    case Compare(
      :final relation,
      left: ConstInt(value: final a),
      right: ConstInt(value: final b),
    ):
      return ConstInt(compareValues(relation, a, b) ? 1 : 0);
    case Compare(
      :final relation,
      left: ConstFloat(value: final a),
      right: ConstFloat(value: final b),
    ):
      return ConstInt(compareValues(relation, a, b) ? 1 : 0);
    case FloatBinary(
      :final op,
      left: ConstFloat(value: final a),
      right: ConstFloat(value: final b),
    ):
      final value = evaluateFloat(op, a, b);
      if (!value.isNaN) return ConstFloat(value);
    default:
      break;
  }
  return instruction;
}

/// Substitutes only where an operand has changed. Call sites retain their
/// source locations, including an outer inlined call.
LirInstruction _operands(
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

LirTerminator _end(
  LirTerminator end,
  LirEdge Function(LirEdge) edge,
  LirValue Function(LirValue) use,
  Map<LirValue, LirValue> renamed,
) => switch (end) {
  Jump(edge: final old) => Jump(edge(old)),
  Branch(:final condition, :final ifTrue, :final ifFalse) => switch (use(
    condition,
  )) {
    ConstInt(:final value) => Jump(edge(value == 0 ? ifFalse : ifTrue)),
    final value => Branch(value, edge(ifTrue), edge(ifFalse)),
  },
  Return(:final value?) => Return(use(value)),
  Throw(:final exception, :final trace) => Throw(use(exception), use(trace)),
  Invoke(:final call, :final onReturn, :final onThrow) => Invoke(
    _operands(call, use, renamed) as LirCall,
    edge(onReturn),
    edge(onThrow),
  ),
  _ => end,
};

void _removeUnused(List<LirBlock> blocks) {
  final needed = <LirValue>{};
  final pending = <LirValue>[];
  for (final block in blocks) {
    for (final instruction in block.instructions) {
      // Taking an address also keeps the reference live across safepoints.
      if (instruction
          case Packed() ||
              Store() ||
              LirCall() ||
              Resume() ||
              Load() ||
              Convert(op: .refToInt)) {
        pending.add(instruction);
      }
    }
    final end = block.terminator!;
    pending.addAll(end.inputs);
    if (end is Invoke) pending.addAll(end.call.inputs);
    for (final edge in end.edges) {
      pending.addAll(edge.arguments);
    }
  }
  while (pending.isNotEmpty) {
    final value = pending.removeLast();
    if (needed.add(value) && value is LirInstruction) {
      pending.addAll(value.inputs);
    }
  }
  for (final block in blocks) {
    block.instructions.removeWhere((i) => !needed.contains(i));
  }
}

void _thread(List<LirBlock> blocks) {
  final targets = <LirBlock, LirBlock>{};
  LirEdge through(LirEdge edge) {
    if (edge.target.parameters.isNotEmpty) return edge;
    var target = edge.target;
    final seen = <LirBlock>{};
    while (target.parameters.isEmpty &&
        target.instructions.isEmpty &&
        target.terminator is Jump) {
      final known = targets[target];
      if (known != null) {
        target = known;
        break;
      }
      if (!seen.add(target)) break;
      final next = (target.terminator! as Jump).edge;
      if (next.arguments.isNotEmpty) break;
      target = next.target;
    }
    for (final block in seen) {
      targets[block] = target;
    }
    return target == edge.target ? edge : LirEdge(target);
  }

  for (final block in blocks) {
    final end = block.terminator!;
    block.terminator = switch (end) {
      Jump(:final edge) => Jump(through(edge)),
      Branch(:final condition, :final ifTrue, :final ifFalse) => Branch(
        condition,
        through(ifTrue),
        through(ifFalse),
      ),
      Invoke(:final call, :final onReturn, :final onThrow) => Invoke(
        call,
        through(onReturn),
        through(onThrow),
      ),
      _ => end,
    };
  }
}
