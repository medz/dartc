part of '../dartc_lowering.dart';

typedef _Area = ({
  Declaration target,
  ValueId first,
  int tag,
  int kept,
  int transient,
});

/// The entry can keep the first tree and reuse a second region
/// between disjoint traversals of trees built by the same function.
final class _ConstructionGrants(CallInputs inputs, HeapCalls calls) {
  final sums = <Declaration, _LayerSum>{};
  final owners = <Declaration, _Area>{};
  final builders = <Declaration, _Layers>{};

  this {
    for (final f in inputs.bodies) {
      final target = f.declaration;
      if (!f.signature.returnsReference ||
          f.parameters.length != 1 ||
          !calls.collecting.contains(target)) {
        continue;
      }
      final n = f.parameters.single;
      if (!f.callees.contains(target)) continue;
      final shape = _Layers.recognize(f);
      if (shape == null) continue;
      final caller = _caller(inputs, target, n);
      if (caller == null || !inputs.roots.contains(caller)) continue;
      final owner = inputs[caller]!;
      final area = _plan(owner, calls, target, shape);
      if (area == null) continue;
      final readers = _readers(inputs, owner, target, shape);
      if (readers == null) continue;
      sums.addAll(readers);
      builders[target] = shape;
      owners[caller] = area;
    }
  }

  // A private builder can receive space from exactly one external caller.
  static Declaration? _caller(
    CallInputs inputs,
    Declaration target,
    ValueId n,
  ) {
    final incoming = inputs._incoming[(target, n)];
    if (incoming == null) return null;
    Declaration? caller;
    for (final (from, _) in incoming) {
      if (from == target) continue;
      if (caller != null && caller != from) return null;
      caller = from;
    }
    return caller;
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
        final body = inputs[target];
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

  // Only the first result can outlive its region. Other results share
  // the suffix of the grant, one at a time. No collection may intervene.
  static _Area? _plan(
    MirFunction body,
    HeapCalls calls,
    Declaration target,
    _Layers shape,
  ) {
    final uses = body.regions(calls);
    final bounds = _LoopBounds(body);
    ValueId? first;
    var kept = 0, transient = 0;
    for (final block in body.blocks) {
      final regions = uses[block.id]!;
      var until = -1;
      for (final (i, (id, op)) in block.definitions.indexed) {
        if (!_movesCursor(op, calls)) continue;
        if (op is! StaticCall || op.target != target) return null;
        final rank = op.arguments.single;
        final depth = first == null
            ? bounds.literal(rank)
            : bounds.bound(rank, block.id);
        if (depth == null) return null;
        final bytes = shape.bytes(depth);
        if (bytes == null) return null;
        if (first == null) {
          if (block.id != body.blocks.first.id) return null;
          first = id;
          kept = bytes;
        } else {
          final last = regions[i];
          if (last == null || i <= until) return null;
          until = last;
          if (bytes > transient) transient = bytes;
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
    final ValueId destination;
    if (id == area.first) {
      destination = _add(
        CallDirect(
          allocateObject,
          [_number(area.tag), _number(area.kept + area.transient)],
          signature: const CallSignature(returnsReference: true),
          collects: true,
        ),
      );
      _temporary = _add(ObjectAddress(destination, _number(area.kept)));
    } else {
      destination = _temporary;
    }
    return CallDirect(call.target, [
      ...call.arguments,
      destination,
    ], signature: call.signature);
  }
}

/// A nonnegative literal, or a loop parameter that still satisfies its
/// last test. Check all initial values and every update, including the
/// one that first exceeds the upper bound.
final class _LoopBounds(final MirFunction body) {
  late final _blocks = body.indexBlocks();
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
