part of '../dartc_driver.dart';

/// Bindings are never undone on a normal edge. First find what a call binds
/// on every return, then intersect incoming facts at every selected body.
Map<Declaration, MirFunction> _bindReads(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots,
  Set<Declaration> lazy,
) {
  if (lazy.isEmpty) return bodies;
  final out = _bindingsOnReturn(bodies, lazy);
  final entries = <Declaration, Set<Declaration>>{}, pending = <Declaration>{};
  void enter(Declaration id, Set<Declaration> bound) {
    if (!bodies.containsKey(id)) return;
    if (_meet(entries, id, bound)) pending.add(id);
  }

  for (final root in roots) {
    enter(root, const {});
  }
  while (pending.isNotEmpty) {
    final id = pending.first;
    pending.remove(id);
    _bindingFlow(bodies[id]!, entries[id]!, out, lazy, (op, bound) {
      if (op is FunctionReference) enter(op.target, const {});
      if (op is StaticCall &&
          !(lazy.contains(op.target) && bound.contains(op.target))) {
        enter(op.target, bound);
      }
      return op;
    });
  }
  return {
    for (final body in bodies.values)
      if (entries[body.declaration] case final bound?)
        body.declaration: _bindingFlow(body, bound, out, lazy, (op, at) {
          if (op is StaticCall &&
              lazy.contains(op.target) &&
              at.contains(op.target)) {
            return ReadBinding((getter: op.target, bound: false));
          }
          return op;
        }).body,
  };
}

Map<Declaration, Set<Declaration>> _bindingsOnReturn(
  Map<Declaration, MirFunction> bodies,
  Set<Declaration> lazy,
) {
  final users = <Declaration, Set<Declaration>>{};
  for (final body in bodies.values) {
    for (final target in body.callees) {
      (users[target] ??= {}).add(body.declaration);
    }
  }
  final out = <Declaration, Set<Declaration>>{
    for (final id in bodies.keys) id: {},
  };
  final pending = bodies.keys.toSet();
  while (pending.isNotEmpty) {
    final id = pending.first;
    pending.remove(id);
    final bound = _bindingFlow(bodies[id]!, const {}, out, lazy, null).bound;
    final prior = out[id]!;
    if (bound.length > prior.length) {
      prior.addAll(bound);
      pending.addAll(users[id] ?? const {});
    }
  }
  return out;
}

bool _meet<K>(Map<K, Set<Declaration>> entries, K key, Set<Declaration> bound) {
  final prior = entries[key];
  if (prior == null) {
    entries[key] = {...bound};
    return true;
  }
  final length = prior.length;
  prior.retainAll(bound);
  return prior.length != length;
}

/// The built slice has forward edges only. A join keeps facts shared by all
/// paths; a getter binds on normal return even if its unbound arm is refused.
({Set<Declaration> bound, MirFunction body}) _bindingFlow(
  MirFunction body,
  Set<Declaration> entry,
  Map<Declaration, Set<Declaration>> out,
  Set<Declaration> lazy,
  MirOp Function(MirOp, Set<Declaration>)? visit,
) {
  final inputs = {
    body.blocks.first.id: {...entry},
  };
  final blocks = <BasicBlock<MirOp>>[];
  Set<Declaration>? returns;
  for (final block in body.blocks) {
    final at = inputs[block.id];
    if (at == null) continue;
    final definitions = <(int, MirOp)>[];
    for (final (id, op) in block.definitions) {
      if (visit != null) definitions.add((id, visit(op, at)));
      switch (op) {
        case StaticCall(:final target):
          if (lazy.contains(target)) {
            at.add(target);
          } else if (out[target] case final bound?) {
            at.addAll(bound);
          }
        case WriteBinding(word: (getter: final getter, bound: true)):
          at.add(getter);
        default:
          break;
      }
    }
    if (block.end is Return) {
      (returns ??= {...at}).retainAll(at);
    } else {
      for (final edge in block.end.edges) {
        _meet(inputs, edge.block, at);
      }
    }
    if (visit != null) {
      blocks.add(
        BasicBlock(block.id, block.parameters, definitions, block.end),
      );
    }
  }
  return (
    bound: returns ?? const {},
    body: visit == null ? body : MirFunction(body.declaration, blocks),
  );
}
