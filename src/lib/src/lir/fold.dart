import 'package:dartc_compiler/graph.dart';

import 'block.dart';
import 'evaluate.dart';
import 'instruction.dart';
import 'integer_facts.dart';
import 'module.dart';
import 'rewrite.dart';
import 'value.dart';

/// All static objects are immutable or isolate-local. [stable] names data
/// symbols with the same guarantee during one pass through a block.
LirFunction foldFunction(LirFunction function, Set<String> stable) {
  final order = reversePostorder(function.entry, _successors);
  final before = <LirBlock, List<LirBlock>>{};
  for (final block in order) {
    for (final child in _successors(block)) {
      (before[child] ??= []).add(block);
    }
  }
  final once = _usedOnce(order);
  final loads = <LirBlock, Map<(String, Width, int, LirValue?), Load>>{};
  final renamed = <LirValue, LirValue>{};
  LirValue use(LirValue value) => renamed[value] ?? value;
  final facts = IntegerFacts(), passed = <LirBlock>{};
  for (final block in order) {
    final prior = before[block];
    if (prior != null && prior.every(passed.contains)) {
      facts.enter(block, [
        for (final from in prior)
          for (final edge in from.terminator!.edges)
            if (edge.target == block) edge,
      ]);
    }
    final available = prior != null && prior.length == 1
        ? {...?loads[prior.single]}
        : <(String, Width, int, LirValue?), Load>{};
    final result = <LirInstruction>[];
    for (final old in block.instructions) {
      final next = rewriteOperands(old, use, renamed);
      final folded = _addressed(_constant(next, result, facts), result, once);
      facts.note(folded);
      if (folded case Load(
        :final base,
        :final width,
        :final offset,
        :final index,
      )) {
        if (_stableSymbol(base, stable) case final symbol?) {
          final key = (symbol, width, offset, index);
          final previous = available[key];
          if (previous != null) {
            renamed[old] = previous;
            continue;
          }
          available[key] = folded;
        }
      } else if (folded case Store(:final base)) {
        _forget(available, base);
      } else if (folded is LirCall || folded is Packed) {
        available.clear();
      }
      if (!identical(folded, old)) renamed[old] = folded;
      result.add(folded);
    }
    block.instructions.replaceRange(0, block.instructions.length, result);
    LirEdge edge(LirEdge edge) => edge.arguments.any(renamed.containsKey)
        ? LirEdge(edge.target, edge.arguments.map(use))
        : edge;
    final end = rewriteEnd(block.terminator!, edge, use, renamed);
    block.terminator = switch (end) {
      Branch(
        condition: ConstInt(:final value),
        :final ifTrue,
        :final ifFalse,
      ) =>
        Jump(value == 0 ? ifFalse : ifTrue),
      _ => end,
    };
    passed.add(block);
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

String? _stableSymbol(LirValue base, Set<String> stable) => switch (base) {
  StaticObject(:final symbol) => symbol,
  SymbolAddress(:final symbol) when stable.contains(symbol) => symbol,
  _ => null,
};

/// The values that only one instruction or edge of [blocks] uses.
Set<LirValue> _usedOnce(List<LirBlock> blocks) {
  final uses = <LirValue, int>{};
  void use(LirValue value) => uses[value] = (uses[value] ?? 0) + 1;
  for (final block in blocks) {
    for (final instruction in block.instructions) {
      instruction.inputs.forEach(use);
    }
    final end = block.terminator!;
    end.inputs.forEach(use);
    if (end case Invoke(:final call)) call.inputs.forEach(use);
    for (final edge in end.edges) {
      edge.arguments.forEach(use);
    }
  }
  return {
    for (final MapEntry(:key, :value) in uses.entries)
      if (value == 1) key,
  };
}

/// Forgets the loads in [available] that a store at [base] may change.
///
/// Objects of the heap hold none of the data of symbols, and the data of
/// different symbols never overlaps. Other addresses may be anywhere.
void _forget(
  Map<(String, Width, int, LirValue?), Load> available,
  LirValue base,
) {
  switch (base) {
    case StaticObject(:final symbol) || SymbolAddress(:final symbol):
      available.removeWhere((key, _) => key.$1 == symbol);
    case LirValue(type: .ref):
      break;
    default:
      available.clear();
  }
}

Iterable<LirBlock> _successors(LirBlock block) =>
    block.terminator!.edges.map((e) => e.target);

/// [instruction] with the parts of the address it accesses that are added to
/// its base moved into its offset and index, adding to [result] what the rest
/// of the address needs.
///
/// A register is added as the index only where the sum is not used again, as
/// both parts would then stay alive instead of the sum.
LirInstruction _addressed(
  LirInstruction instruction,
  List<LirInstruction> result,
  Set<LirValue> once,
) {
  final (base, index) = switch (instruction) {
    Load(:final base, :final index) ||
    Store(:final base, :final index) => (base, index),
    _ => (null, null),
  };
  if (base == null) return instruction;
  final (LirValue rest, LirValue? added) = switch (base) {
    PtrAdd(:final base, :final offset) => (base, offset),
    Convert(
      op: .intToPtr,
      operand: IntBinary(op: .add, :final left, :final right),
    ) =>
      (left, right),
    _ => (base, null),
  };
  if (added == null) return instruction;
  var (from, by, more) = (rest, index, 0);
  if (added case ConstInt(:final value)) {
    more = value;
  } else if (index != null ||
      !once.contains(base) ||
      base is Convert && !once.contains(base.operand)) {
    return instruction;
  } else {
    // The index is what is shifted, to be scaled where it is used.
    final isShifted = rest is IntBinary && rest.op == .shl;
    (from, by) = isShifted ? (added, rest) : (rest, added);
    if (from case IntBinary(
      op: .add,
      :final left,
      right: ConstInt(:final value),
    )) {
      (from, more) = (left, value);
    }
  }
  final LirValue address;
  if (from.type != .i64) {
    address = from;
  } else {
    final converted = Convert(.intToPtr, from);
    result.add(converted);
    address = converted;
  }
  return switch (instruction) {
    Load(:final width, :final offset) => Load(
      width,
      address,
      offset: offset + more,
      index: by,
    ),
    Store(:final width, :final value, :final offset) => Store(
      width,
      address,
      value,
      offset: offset + more,
      index: by,
    ),
    _ => instruction,
  };
}

/// The operations whose operands can change places and be grouped anyhow.
const _associative = {IntOp.add, IntOp.mul, IntOp.and, IntOp.or, IntOp.xor};

/// [instruction] with constant operands folded, adding to [result] what it
/// needs.
LirInstruction _constant(
  LirInstruction instruction,
  List<LirInstruction> result,
  IntegerFacts facts,
) {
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
    // Constants go on the right, where instructions can have them.
    case IntBinary(:final op, left: final ConstInt left, :final right)
        when right is! ConstInt && _associative.contains(op):
      return _constant(IntBinary(op, right, left), result, facts);
    // Two constants of the same operation in a row are one.
    case IntBinary(
          :final op,
          left: IntBinary(
            op: final inner,
            :final left,
            right: ConstInt(value: final a),
          ),
          right: ConstInt(value: final b),
        )
        when inner == op && _associative.contains(op):
      final both = ConstInt(evaluateInt(op, a, b));
      result.add(both);
      return IntBinary(op, left, both);
    case IntBinary(
          op: .div,
          left: final IntBinary left,
          right: ConstInt(value: 2),
        )
        when facts.lowBits.isEven(left):
      final one = ConstInt(1);
      result.add(one);
      return IntBinary(.sar, left, one);
    case Compare(
      :final relation,
      left: ConstInt(value: final a),
      right: ConstInt(value: final b),
    ):
      return ConstInt(compareValues(relation, a, b) ? 1 : 0);
    case Compare(:final relation, :final left, right: ConstInt(:final value))
        when facts.decides(relation, left, value) != null:
      return ConstInt(facts.decides(relation, left, value)! ? 1 : 0);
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
