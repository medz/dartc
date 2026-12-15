part of '../dartc_lowering.dart';

typedef _Area = ({
  Set<Declaration> targets,
  ValueId first,
  int tag,
  int kept,
  int transient,
});

/// A caller can reserve space for disjoint temporary results and at
/// most one retained result. Each private builder receives the address
/// to initialize as a further word argument.
final class _ConstructionGrants(CallInputs inputs, HeapCalls calls) {
  final sums = <Declaration, _LayerSum>{};
  final owners = <Declaration, _Area>{};
  final builders = <Declaration, _Layers>{};
  final chains = <Declaration>{};

  this {
    _chains(inputs, calls);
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

  // The same buffer suffices for private chains consumed in sequence.
  void _chains(CallInputs inputs, HeapCalls calls) {
    final members = <Declaration, Map<Declaration, NewChain>>{};
    for (final f in inputs.bodies) {
      if (!f.signature.returnsReference ||
          !calls.collecting.contains(f.declaration)) {
        continue;
      }
      if (f.blocks
          case [
            BasicBlock(
              parameters: [final n],
              definitions: [(final id, final NewChain chain)],
              end: Return(:final value),
            ),
          ]
          when id == value && n == chain.length) {
        final incoming = inputs._incoming[(f.declaration, n)];
        if (incoming == null || incoming.isEmpty) continue;
        final owner = incoming.first.$1;
        if (incoming.any((arg) => arg.$1 != owner)) continue;
        (members[owner] ??= {})[f.declaration] = chain;
      }
    }
    if (members.isEmpty) return;
    for (final body in inputs.bodies) {
      final group = members[body.declaration];
      if (group == null ||
          body.blocks.length != 1 ||
          body.blocks.single.end is! Return) {
        continue;
      }
      final area = _scratch(body, inputs, calls, group);
      if (area == null) continue;
      chains.addAll(group.keys);
      owners[body.declaration] = area;
    }
  }

  static _Area? _scratch(
    MirFunction f,
    CallInputs inputs,
    HeapCalls calls,
    Map<Declaration, NewChain> group,
  ) {
    final b = f.blocks.single;
    final uses = f.regions(calls)[b.id]!;
    ValueId? first;
    var tag = 0, bytes = 0, until = -1;
    for (final (i, (id, op)) in b.definitions.indexed) {
      if (!_movesCursor(op, calls)) continue;
      if (op is! StaticCall) return null;
      final chain = group[op.target];
      final end = uses[i];
      if (chain == null || end == null || i <= until) return null;
      until = end;
      final n = inputs._literals[(f.declaration, op.arguments.single)];
      final stride = heapFormat.allocationSize(chain.values.length);
      if (n == null || n < 0 || n > heapFormat.groupLength(stride)) {
        return null;
      }
      if (n == 0) continue;
      if (first == null) {
        first = id;
        tag = chain.classTag;
      }
      if (n * stride > bytes) bytes = n * stride;
    }
    if (first == null) return null;
    return (
      targets: group.keys.toSet(),
      first: first,
      tag: tag,
      kept: 0,
      transient: bytes,
    );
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
        } else if (_movesCursor(op, calls)) {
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
      targets: {target},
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
      _temporary = area.kept == 0
          ? base
          : _add(ObjectAddress(base, _add(ConstI64(area.kept))));
      return CallDirect(call.target, [
        ...call.arguments,
        base,
      ], signature: call.signature);
    }
    // Before the first positive request only empty chains can run.
    return CallDirect(call.target, [
      ...call.arguments,
      _temporary ?? _add(ConstI64(0)),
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
