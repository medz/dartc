part of '../dartc_lowering.dart';

typedef _Area = ({
  Declaration target,
  ValueId first,
  int tag,
  int kept,
  int transient,
});

/// A caller with a retained result and a sequence of disjoint temporary
/// results can own a single grant. The builder is private and receives
/// the address to initialize as a further word argument.
final class _ConstructionGrants(CallInputs inputs, HeapCalls calls) {
  final sums = <Declaration, _LayerSum>{};
  final owners = <Declaration, _Area>{};
  final builders = <Declaration, _Layers>{};

  this {
    for (final body in inputs.bodies) {
      final target = body.declaration;
      if (!calls.collecting.contains(target) ||
          !body.signature.returnsReference ||
          !body.callees.contains(target)) {
        continue;
      }
      final shape = _Layers.recognize(body);
      if (shape == null) continue;
      final incoming = inputs._incoming[(target, body.parameters.single)];
      if (incoming == null) continue;
      final callers = {
        for (final (from, _) in incoming)
          if (from != target) from,
      };
      if (callers.length != 1 || !inputs.roots.contains(callers.single)) {
        continue;
      }
      final owner = inputs.bodies.firstWhere(
        (f) => f.declaration == callers.single,
      );
      final area = _plan(owner, target, shape, calls);
      if (area == null) continue;
      final readers = _readers(inputs, owner, target, shape);
      if (readers == null) continue;
      sums.addAll(readers);
      builders[target] = shape;
      owners[owner.declaration] = area;
    }
  }

  // Every external argument to a reader must come from this builder.
  // The builder's results may flow only to readers. In particular no
  // caller can keep a writable alias to the tree or any of its children.
  static Map<Declaration, _LayerSum>? _readers(
    CallInputs inputs,
    MirFunction owner,
    Declaration builder,
    _Layers shape,
  ) {
    final outputs = {
      for (final b in owner.blocks)
        for (final (id, op) in b.definitions)
          if (op is StaticCall && op.target == builder) id,
    };
    final sums = <Declaration, _LayerSum>{};
    for (final b in owner.blocks) {
      if (b.end.edges.any((e) => e.arguments.any(outputs.contains))) {
        return null;
      }
      if (b.end case Return(:final value) when outputs.contains(value)) {
        return null;
      }
      if (b.end case Branch(:final condition)
          when outputs.contains(condition)) {
        return null;
      }
      for (final (_, op) in b.definitions) {
        if (!mirInputs(op).any(outputs.contains)) continue;
        if (op is! StaticCall || op.arguments.length != 1) return null;
        final target = op.target;
        if (sums.containsKey(target)) continue;
        final body = inputs.bodies
            .where((f) => f.declaration == target)
            .firstOrNull;
        if (body == null) return null;
        final sum = _LayerSum.recognize(body, shape);
        if (sum == null) return null;
        final incoming = inputs._incoming[(target, body.parameters.single)];
        if (incoming == null ||
            incoming.any(
              (arg) =>
                  arg.$1 != target &&
                  (arg.$1 != owner.declaration || !outputs.contains(arg.$2)),
            )) {
          return null;
        }
        sums[target] = sum;
      }
    }
    return sums.isEmpty ? null : sums;
  }

  static _Area? _plan(
    MirFunction body,
    Declaration target,
    _Layers shape,
    HeapCalls calls,
  ) {
    final uses = body.regions(calls);
    final bounds = _LoopBounds(body);
    ValueId? first;
    var kept = 0, transient = 0;
    for (final block in body.blocks) {
      final regions = uses[block.id]!;
      var until = -1;
      for (final (i, (id, op)) in block.definitions.indexed) {
        if (op is StaticCall && op.target == target) {
          final arg = op.arguments.single;
          if (first == null) {
            if (block.id != body.blocks.first.id) return null;
            final depth = bounds.literal(arg);
            if (depth == null) return null;
            final bytes = shape.bytes(depth);
            if (bytes == null) return null;
            first = id;
            kept = bytes;
          } else {
            final last = regions[i];
            if (last == null || i <= until) return null;
            until = last;
            final depth = bounds.bound(arg, block.id);
            if (depth == null) return null;
            final bytes = shape.bytes(depth);
            if (bytes == null) return null;
            if (bytes > transient) transient = bytes;
          }
        } else if (op.heapAllocation != null ||
            op is Invoke ||
            op is StaticCall && calls.collecting.contains(op.target)) {
          // A collection could reclaim part of the unfinished grant.
          return null;
        }
      }
    }
    if (first == null ||
        transient == 0 ||
        kept > heapFormat.reservationBytes - transient) {
      return null;
    }
    return (
      target: target,
      first: first,
      tag: shape.tag,
      kept: kept,
      transient: transient,
    );
  }
}

extension on _Lowering {
  CallDirect _constructIn(ValueId id, StaticCall call, _Area area) {
    if (id == area.first) {
      final base = _add(
        CallDirect(
          allocateObject,
          [
            _add(ConstI64(area.tag)),
            _add(ConstI64(area.kept + area.transient)),
          ],
          signature: const CallSignature(returnsReference: true),
          collects: true,
        ),
      );
      _temporary = _add(ObjectAddress(base, _add(ConstI64(area.kept))));
      return CallDirect(call.target, [
        ...call.arguments,
        base,
      ], signature: call.signature);
    }
    return CallDirect(call.target, [
      ...call.arguments,
      _temporary!,
    ], signature: call.signature);
  }
}

/// A nonnegative literal, or a loop parameter that still satisfies its
/// last test. Check all initial values and every update, including the
/// one that first exceeds the upper bound.
final class _LoopBounds(final MirFunction body) {
  late final _blocks = {for (final b in body.blocks) b.id: b};
  late final _defs = {
    for (final b in body.blocks)
      for (final (id, op) in b.definitions) id: (b.id, op),
  };
  late final _owners = {
    for (final b in body.blocks)
      for (final p in b.parameters) p: b,
  };

  int? literal(ValueId id) => switch (_defs[id]?.$2) {
    IntLiteral(:final value) when value >= 0 => value,
    _ => null,
  };

  int? bound(ValueId id, BlockId use) {
    final direct = literal(id);
    if (direct != null) return direct;
    final head = _owners[id];
    if (head == null || head.id == body.blocks.first.id) return null;
    final end = head.end;
    if (end is! Branch) return null;
    var test = _defs[end.condition]?.$2;
    var inverted = false;
    if (test case WordEquals(:final left, :final right)
        when literal(right) == 0) {
      test = _defs[left]?.$2;
      inverted = true;
    }
    if (test is! IntLess) return null;
    final inclusive = test.right == id;
    if (!inclusive && test.left != id) return null;
    final limit = literal(inclusive ? test.left : test.right);
    if (limit == null || !inclusive && limit == 0) return null;
    final maximum = inclusive ? limit : limit - 1;
    // After taking the failing edge, a use must first pass the test
    // again. Also exclude any path that bypasses this header.
    final other = inclusive != inverted ? end.yes : end.no;
    final excluded = <BlockId>{head.id};
    final pending = [body.blocks.first.id, other.block];
    while (pending.isNotEmpty) {
      final k = pending.removeLast();
      if (!excluded.add(k)) continue;
      for (final edge in _blocks[k]!.end.edges) {
        pending.add(edge.block);
      }
    }
    if (excluded.contains(use)) return null;
    final index = head.parameters.indexOf(id);
    for (final block in body.blocks) {
      for (final edge in block.end.edges) {
        if (edge.block != head.id) continue;
        final v = edge.arguments[index];
        if (literal(v) != null || v == id) continue;
        if (_defs[v] case (final where, IntAdd(:final left, :final right))
            when left == id && !excluded.contains(where)) {
          final add = literal(right);
          if (add != null && add <= 0x7fffffffffffffff - maximum) continue;
        }
        return null;
      }
    }
    return maximum;
  }
}
