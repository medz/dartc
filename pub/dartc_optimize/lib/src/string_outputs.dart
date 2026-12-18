part of '../dartc_optimize.dart';

typedef _Writer = ({Declaration target, String before, String after});

/// Summarize a private output function on a non-null String. Follow only
/// decided edges, once per block. The path must return the sole write,
/// possibly surrounding the argument with constant text.
_Writer? _writer(MirFunction f) {
  if (f.parameters.length != 1 || !f.signature.references.contains(0)) {
    return null;
  }
  final input = {f.parameters.single};
  final literals = <ValueId, String>{};
  final checks = <ValueId>{};
  final visited = <BlockId>{};
  final blocks = f.indexBlocks();
  var b = f.blocks.first;
  while (visited.add(b.id)) {
    final defs = b.definitions;
    for (var i = 0; i < defs.length; i++) {
      final (id, op) = defs[i];
      switch (op) {
        case NullLiteral():
          break;
        case ConstantReference(text: final s?):
          literals[id] = s;
        case IsNull(:final value) when input.contains(value):
          checks.add(id);
        case JoinStrings(:final values) when i + 2 == defs.length:
          final (result, write) = defs.last;
          if (b.end is! Return ||
              (b.end as Return).value != result ||
              write is! WriteString ||
              write.value != id) {
            return null;
          }
          final at = values.indexWhere(input.contains);
          if (at < 0) return null;
          final left = values.take(at), right = values.skip(at + 1);
          if (!left.every(literals.containsKey) ||
              !right.every(literals.containsKey)) {
            return null;
          }
          String literal(ValueId v) => literals[v]!;
          return (
            target: write.target,
            before: left.map(literal).join(),
            after: right.map(literal).join(),
          );
        default:
          return null;
      }
    }
    final edge = switch (b.end) {
      Jump(:final edge) => edge,
      Branch(:final condition, :final no) when checks.contains(condition) => no,
      _ => null,
    };
    if (edge == null) return null;
    b = blocks[edge.block]!;
    for (final (i, arg) in edge.arguments.indexed) {
      if (!input.contains(arg)) return null;
      input.add(b.parameters[i]);
    }
  }
  return null;
}

/// A single-use tree of joins and decimal conversions is observed only
/// as UTF-8. Keep all integer computations at their original positions.
/// Merge adjacent literals before encoding so a surrogate pair may
/// straddle the boundary. Shared, escaped and dynamically formatted
/// Strings keep their original representation.
MirFunction projectStringOutputs(
  MirFunction f,
  Map<Declaration, MirFunction> functions, {
  required bool Function(IntegerText) reserve,
}) {
  if (!f.blocks.any((b) => b.definitions.any((d) => d.$2 is JoinStrings))) {
    return f;
  }
  final ops = f.indexDefinitions(), uses = _useCounts(f);
  final writers = <Declaration, _Writer?>{};
  final edits = <ValueId, List<(ValueId, MirOp)>>{};
  for (final b in f.blocks) {
    for (final (id, op) in b.definitions) {
      final source = switch (op) {
        WriteString(:final value) ||
        StaticCall(arguments: [final value]) => value,
        _ => null,
      };
      if (source == null || ops[source] is! JoinStrings) continue;
      final writer = switch (op) {
        WriteString(:final target) => (target: target, before: '', after: ''),
        StaticCall(:final target) => writers.putIfAbsent(target, () {
          final g = functions[target];
          return g == null ? null : _writer(g);
        }),
        _ => null,
      };
      if (writer == null) continue;
      final remove = <ValueId>[];
      final text = _privateText(source, writer, ops, uses, remove);
      if (text == null || text is IntegerText && !reserve(text)) continue;
      for (final v in remove) {
        edits[v] = const [];
      }
      edits[id] = [
        (source, text),
        (id, StaticCall(writer.target, [source])),
      ];
    }
  }
  return edits.isEmpty ? f : _substitute(f, edits, f.valueLimit);
}

/// Every interior value has one use, and every leaf is a literal or
/// decimal conversion. A join parameter or a call stops the traversal.
MirOp? _privateText(
  ValueId root,
  _Writer writer,
  Map<ValueId, MirOp> ops,
  Map<ValueId, int> uses,
  List<ValueId> remove,
) {
  final pending = [root];
  final literals = <String>[];
  final integers = <ValueId>[];
  final text = StringBuffer(writer.before);
  while (pending.isNotEmpty) {
    final v = pending.removeLast(), op = ops[v];
    if (uses[v] == 1) {
      remove.add(v);
    } else if (op is! ConstantReference) {
      return null;
    }
    switch (op) {
      case JoinStrings(:final values):
        pending.addAll(values.reversed);
      case ConstantReference(text: final s?):
        text.write(s);
      case StaticCall(target: integerString, arguments: [final value]):
        literals.add(text.toString());
        text.clear();
        integers.add(value);
      default:
        return null;
    }
  }
  text.write(writer.after);
  if (integers.isEmpty) return StringLiteral(text.toString());
  literals.add(text.toString());
  return IntegerText(literals, integers);
}
