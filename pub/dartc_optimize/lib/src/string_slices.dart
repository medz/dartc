part of '../dartc_optimize.dart';

extension StringSlices on LeafInliner {
  /// A slice with no observer except length and checked unit reads needs
  /// no identity or storage. Keep the owner, not a pointer into its data,
  /// across intervening calls. Each check stays at its original use.
  MirFunction borrowSlices(MirFunction body, {required int maxValues}) {
    if (!body.blocks.any(
      (b) =>
          b.definitions.any((d) => d.$2 is StringUnit || d.$2 is StringLength),
    )) {
      return body;
    }
    final observed = <ValueId>{}, indexed = <ValueId, int>{};
    for (final block in body.blocks) {
      for (final (_, op) in block.definitions) {
        switch (op) {
          case StringLength(:final value):
            indexed[value] ??= 0;
          case StringUnit(:final value, :final index):
            observed.add(index);
            indexed[value] = (indexed[value] ?? 0) + 1;
          default:
            observed.addAll(mirInputs(op));
        }
      }
      observed.addAll(block.end.inputs);
    }
    final spans = <ValueId>{};
    final calls = <ValueId, MirFunction>{};
    final normal = <ValueId, ValueId>{};
    var left = maxValues - body.valueLimit;
    final ops = body.indexDefinitions();
    for (final MapEntry(key: id, value: reads) in indexed.entries) {
      final op = ops[id];
      if (op is! StaticCall || observed.contains(id) || reads > left) continue;
      if (op.target != sliceString) {
        final f = _bodies[op.target];
        if (f == null ||
            f == body ||
            body.signature.recordResult != 0 ||
            _uses[op.target] != 1 ||
            reads + f.valueLimit > left) {
          continue;
        }
        final result = _checkedSlice(f);
        if (result == null) continue;
        normal[id] = result;
        calls[id] = f;
        left -= f.valueLimit;
      }
      spans.add(id);
      left -= reads;
    }
    if (spans.isEmpty) return body;
    final expanded = calls.isEmpty
        ? body
        : _splice(body, calls, normal: normal);
    return _projectSlices(expanded, spans);
  }
}

/// An acyclic accessor returning a single checked slice. All other exits
/// are uncaught command failures. No copied frame allocation or handler.
ValueId? _checkedSlice(MirFunction f) {
  if (!f.signature.returnsReference ||
      f.signature.carriesRecords ||
      !f.callees.contains(sliceString)) {
    return null;
  }
  ValueId? result;
  for (final b in f.blocks) {
    if (b.end.edges.any((e) => e.block.index <= b.id.index)) return null;
    for (final (id, op) in b.definitions) {
      if (_arithmetic(op) || op is StringLength || op is StringLiteral) {
        continue;
      }
      if (b.end is! Return ||
          (b.end as Return).value != id ||
          op is! StaticCall) {
        return null;
      }
      if (op.target == commandError) continue;
      if (op.target != sliceString || result != null) return null;
      result = id;
    }
    if (b.end case Return(:final value)) {
      final last = b.definitions.lastOrNull;
      if (last?.$1 != value || last?.$2 is! StaticCall) return null;
    }
  }
  return result;
}

MirFunction _projectSlices(MirFunction body, Set<ValueId> spans) {
  final ops = body.indexDefinitions();
  final aliases = <ValueId, ValueId>{};
  final changes = <ValueId, List<(ValueId, MirOp)>>{};
  var next = body.valueLimit;
  for (final id in spans) {
    final [_, start, end] = (ops[id] as StaticCall).arguments;
    // Addition and subtraction are inverse even for wrapping Dart ints.
    if (ops[end] case IntAdd(:final left, :final right) when left == start) {
      aliases[id] = right;
    } else {
      changes[id] = [(id, IntSubtract(end, start))];
    }
  }
  for (final MapEntry(key: id, value: op) in ops.entries) {
    if (op is StringLength && spans.contains(op.value)) {
      aliases[id] = op.value;
    } else if (op is StringUnit && spans.contains(op.value)) {
      final [owner, start, _] = (ops[op.value] as StaticCall).arguments;
      final zero = _literalIs(ops[op.index], 0);
      final at = zero ? start : ValueId(next++);
      changes[id] = [
        if (!zero) (at, IntAdd(start, op.index)),
        (id, StringUnit(owner, at, op.wideTag)),
      ];
    }
  }
  return _substitute(body, changes, next, aliases: aliases);
}
