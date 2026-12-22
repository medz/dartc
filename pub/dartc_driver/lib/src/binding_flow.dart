part of '../dartc_driver.dart';

/// Bindings are never undone on a normal edge. First find what a call binds
/// on every return, then intersect incoming facts at every selected body.
Map<Declaration, MirFunction> _bindReads(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots,
  Map<Declaration, BindingWord?> lazy,
) {
  if (lazy.isEmpty) return bodies;
  final observed = <Declaration>{};
  final calls = <Declaration, Set<Declaration>>{};
  for (final body in bodies.values) {
    final targets = calls[body.declaration] = <Declaration>{};
    for (final block in body.blocks) {
      for (final (_, op) in block.definitions) {
        if (op case StaticCall(:final target)) {
          if (lazy[target] != null) {
            observed.add(target);
          } else if (bodies.containsKey(target)) {
            targets.add(target);
          }
        }
      }
    }
  }
  if (observed.isEmpty) return bodies;
  final out = _bindingsOnReturn(bodies, observed, calls);
  final entries = <Declaration, Set<Declaration>>{};
  final pending = _Pending(const []);
  void enter(Declaration id, Set<Declaration> bound) {
    if (!bodies.containsKey(id)) return;
    if (_meet(entries, id, bound)) pending.add(id);
  }

  for (final root in roots) {
    enter(root, const {});
  }
  while (pending.isNotEmpty) {
    final id = pending.next();
    _bindingFlow(bodies[id]!, entries[id]!, out, observed, (op, bound) {
      if (op case FunctionOp(:final named)) {
        for (final target in named) {
          enter(target, const {});
        }
      }
      if (op is StaticCall &&
          !(observed.contains(op.target) && bound.contains(op.target))) {
        // A throw also leads to the report of an object that nothing catches.
        for (final target in op.callees) {
          enter(target, bound);
        }
      }
      return op;
    });
  }
  return {
    for (final body in bodies.values)
      if (entries[body.declaration] case final bound?)
        body.declaration: _bindingFlow(body, bound, out, observed, (op, at) {
          if (op case StaticCall(:final target)
              when observed.contains(target) && at.contains(target)) {
            return ReadBinding(lazy[target]!);
          }
          return op;
        }).body,
  };
}

Map<Declaration, Set<Declaration>> _bindingsOnReturn(
  Map<Declaration, MirFunction> bodies,
  Set<Declaration> observed,
  Map<Declaration, Set<Declaration>> calls,
) {
  final users = _callers(calls);
  final out = <Declaration, Set<Declaration>>{
    for (final id in bodies.keys) id: {},
  };
  for (final component in _calleeFirst(calls, users)) {
    final pending = _Pending(component);
    while (pending.isNotEmpty) {
      final id = pending.next();
      final bound = _bindingFlow(
        bodies[id]!,
        const {},
        out,
        observed,
        (op, _) => op,
      ).bound;
      if (bound.length == out[id]!.length) continue;
      out[id] = bound;
      (users[id] ?? const {}).where(component.contains).forEach(pending.add);
    }
  }
  return out;
}

/// Bodies to look at again, first come first served, each at most once.
final class _Pending(Iterable<Declaration> first) {
  final _queue = Queue.of(first), _waiting = first.toSet();

  bool get isNotEmpty => _queue.isNotEmpty;

  void add(Declaration id) {
    if (_waiting.add(id)) _queue.add(id);
  }

  Declaration next() {
    final id = _queue.removeFirst();
    _waiting.remove(id);
    return id;
  }
}

Map<Declaration, Set<Declaration>> _callers(
  Map<Declaration, Set<Declaration>> calls,
) {
  final users = <Declaration, Set<Declaration>>{};
  for (final MapEntry(key: caller, value: targets) in calls.entries) {
    for (final target in targets) {
      (users[target] ??= {}).add(caller);
    }
  }
  return users;
}

/// The bodies that can lead back to themselves.
Set<Declaration> _recursive(Map<Declaration, MirFunction> bodies) {
  final calls = {
    for (final MapEntry(:key, :value) in bodies.entries)
      key: value.callees.where(bodies.containsKey).toSet(),
  };
  return {
    for (final group in _calleeFirst(calls, _callers(calls)))
      if (group.length > 1 || calls[group.single]!.contains(group.single))
        ...group,
  };
}

/// Find mutually recursive groups with two graph walks. Only calls within a
/// group can change a summary after its first pass.
Iterable<Set<Declaration>> _calleeFirst(
  Map<Declaration, Set<Declaration>> calls,
  Map<Declaration, Set<Declaration>> users,
) {
  final visited = <Declaration>{}, order = <Declaration>[];
  final frames = <(Declaration, Iterator<Declaration>)>[];
  for (final root in calls.keys) {
    if (!visited.add(root)) continue;
    frames.add((root, calls[root]!.iterator));
    while (frames.isNotEmpty) {
      final (id, next) = frames.last;
      if (!next.moveNext()) {
        order.add(id);
        frames.removeLast();
      } else if (visited.add(next.current)) {
        frames.add((next.current, calls[next.current]!.iterator));
      }
    }
  }

  final groups = <Set<Declaration>>[], pending = <Declaration>[];
  visited.clear();
  for (final root in order.reversed) {
    if (!visited.add(root)) continue;
    final group = {root};
    pending.add(root);
    while (pending.isNotEmpty) {
      for (final user in users[pending.removeLast()] ?? const <Declaration>{}) {
        if (visited.add(user)) {
          group.add(user);
          pending.add(user);
        }
      }
    }
    groups.add(group);
  }
  return groups.reversed;
}

/// A loop header can receive a different value after the first iteration.
/// Only propagate equal arguments at joins with all predecessors visited.
MirFunction _pruneIntegerBranches(MirFunction body) {
  if (body.blocks.length == 1) return body;
  final headers = {
    for (final block in body.blocks)
      for (final edge in block.end.edges)
        if (edge.block.index <= block.id.index) edge.block,
  };
  final values = <ValueId, int>{};
  final inputs = {
    body.blocks.first.id: List<int?>.filled(body.parameters.length, null),
  };
  final blocks = <BasicBlock<MirOp>>[];
  int? valueOf(ValueId id) => values[id];
  var changed = false;
  for (final block in body.blocks) {
    final arguments = inputs[block.id];
    if (arguments == null) continue;
    if (!headers.contains(block.id)) {
      for (final (i, parameter) in block.parameters.indexed) {
        if (arguments[i] case final value?) values[parameter] = value;
      }
    }
    for (final (id, op) in block.definitions) {
      if (_integerValue(op, valueOf) case final value?) {
        values[id] = value;
      }
    }
    var end = block.end;
    if (end case Branch(:final condition, :final yes, :final no)) {
      if (values[condition] case final value?) {
        end = Jump(value == 0 ? no : yes);
        changed = true;
      }
    }
    for (final edge in end.edges) {
      final prior = inputs[edge.block];
      if (prior == null) {
        inputs[edge.block] = [for (final arg in edge.arguments) values[arg]];
      } else {
        for (final (i, arg) in edge.arguments.indexed) {
          if (prior[i] != values[arg]) prior[i] = null;
        }
      }
    }
    blocks.add(identical(end, block.end) ? block : block.changed(end: end));
  }
  return changed ? body.withBlocks(pruneScalars(blocks)) : body;
}

int? _integerValue(MirOp op, int? Function(ValueId) read) => switch (op) {
  IntLiteral(:final value) => value,
  IntAdd(:final left, :final right) ||
  IntSubtract(:final left, :final right) ||
  IntMultiply(:final left, :final right) ||
  IntAnd(:final left, :final right) ||
  WordEquals(:final left, :final right) ||
  IntLess(:final left, :final right) => switch ((read(left), read(right))) {
    (final int a, final int b) => switch (op) {
      IntAdd() => a + b,
      IntSubtract() => a - b,
      IntMultiply() => a * b,
      IntAnd() => a & b,
      WordEquals() => a == b ? 1 : 0,
      _ => a < b ? 1 : 0,
    },
    _ => null,
  },
  _ => null,
};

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

/// Binding is monotone. A back edge to a dominating header can only add
/// facts to those true on entry, so the first iteration determines the meet.
/// A write matters here only when some body can invoke that getter.
({Set<Declaration> bound, MirFunction body}) _bindingFlow(
  MirFunction body,
  Set<Declaration> entry,
  Map<Declaration, Set<Declaration>> out,
  Set<Declaration> observed,
  MirOp Function(MirOp, Set<Declaration>) visit,
) {
  final inputs = {
    body.blocks.first.id: {...entry},
  };
  final blocks = <BasicBlock<MirOp>>[];
  var changed = false;
  Set<Declaration>? returns;
  for (final block in body.blocks) {
    final at = inputs[block.id];
    if (at == null) continue;
    List<(ValueId, MirOp)>? definitions;
    var thrown = at;
    for (final (i, (id, op)) in block.definitions.indexed) {
      // A call that throws can stop before it binds anything.
      if (block.catches(id)) thrown = {...at};
      final next = visit(op, at);
      if (definitions != null || !identical(next, op)) {
        (definitions ??= block.definitions.sublist(0, i)).add((id, next));
      }
      switch (op) {
        case StaticCall(:final target):
          if (observed.contains(target)) {
            at.add(target);
          } else if (out[target] case final bound?) {
            at.addAll(bound);
          }
        case WriteBinding(:final word) when observed.contains(word.getter):
          at.add(word.getter);
        default:
          break;
      }
    }
    // A read of a word throws nothing, so it leaves its handler.
    final end = switch (block.end) {
      Catch(:final next) when definitions?.last.$2.effects.calls == false =>
        Jump(next),
      final end => end,
    };
    if (end is Return) {
      (returns ??= {...at}).retainAll(at);
    } else {
      for (final edge in end.edges) {
        if (edge.block.index <= block.id.index) continue;
        final caught = switch (end) {
          Catch(:final handler) => edge == handler,
          _ => false,
        };
        _meet(inputs, edge.block, caught ? thrown : at);
      }
    }
    changed |= definitions != null;
    blocks.add(
      definitions == null
          ? block
          : block.changed(definitions: definitions, end: end),
    );
  }
  changed |= blocks.length != body.blocks.length;
  return (
    bound: returns ?? const {},
    body: changed ? body.withBlocks(blocks) : body,
  );
}
