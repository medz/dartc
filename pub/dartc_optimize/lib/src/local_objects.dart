part of '../dartc_optimize.dart';

extension LocalObjects on LeafInliner {
  /// The body of [target], with those of the calls in it where only they keep
  /// it from making an object.
  _Leaf? _making(Declaration target, int maxValues) {
    final leaf = _leaf(target);
    if (leaf == null || leaf.makes || !leaf.mayMake) return leaf;
    final opened = _opened(target, maxValues);
    return opened != null && opened.makes ? opened : leaf;
  }

  /// The body of [target], with those of the calls in it that make an object or
  /// only use the fields of one. None if there are no such calls, or if it has
  /// more than [maxValues] with them: a function that calls another one twice
  /// has twice its operations, and so on for each that calls such a function.
  _Leaf? _opened(Declaration target, int maxValues) {
    if (_opens.containsKey(target)) return _opens[target];
    // Functions that call each other find nothing here.
    _opens[target] = null;
    final leaf = _leaf(target);
    if (leaf == null || leaf.loops) return null;
    final bodies = <ValueId, MirFunction>{};
    var values = leaf.body.valueLimit;
    for (final block in leaf.body.blocks) {
      if (block.cold || !block.has(.call)) continue;
      for (final (id, op) in block.definitions) {
        if (op is! StaticCall || block.catches(id)) continue;
        final inner = _making(op.target, maxValues);
        if (inner == null || op.arguments.isEmpty) continue;
        if (!inner.makes && !inner.uses(0)) continue;
        if ((values += inner.body.valueLimit) > maxValues) return null;
        bodies[id] = inner.body;
      }
    }
    if (bodies.isEmpty) return null;
    return _opens[target] = _Leaf(_joinPaths(_moveBodies(leaf.body, bodies)));
  }

  /// Puts into [function] what makes an object and what uses it, if only that
  /// keeps the object from being its fields. The bodies take the place of the
  /// calls and of the allocation.
  ///
  /// What stands here then can show another such object. [inlined] has the
  /// functions that a call before this one took, and each is taken only once,
  /// so that the calls end. If there was no room for all, a function that calls
  /// none can come back: each round leaves fewer calls, and [function] is
  /// smaller once the objects are gone.
  MirFunction inlineLocals(
    MirFunction function,
    Set<Declaration> inlined, {
    required int maxValues,
  }) {
    if (!function.has(.call)) return function;
    final objects = _LocalObjects(this, function, inlined, maxValues);
    if (objects.found.isEmpty) return function;
    final bodies = <ValueId, _Leaf>{};
    var values = function.valueLimit, hasRoom = true;
    for (final calls in {...objects.found.values}) {
      final size = calls.values.fold(0, (n, leaf) => n + leaf.body.valueLimit);
      if (values + size > maxValues) {
        hasRoom = false;
        continue;
      }
      values += size;
      bodies.addAll(calls);
    }
    if (bodies.isEmpty) return function;
    for (final block in function.blocks) {
      if (!block.has(.call)) continue;
      for (final (id, op) in block.definitions) {
        if (op is! StaticCall) continue;
        if (bodies[id] case final leaf? when hasRoom || leaf.callsOthers) {
          inlined.add(op.target);
        }
      }
    }
    return _moveBodies(function, {
      for (final MapEntry(:key, :value) in bodies.entries) key: value.body,
    });
  }
}

/// The new objects of [function] that would be only their fields without the
/// calls that make and use them.
final class _LocalObjects(
  final LeafInliner inliner,
  final MirFunction function,
  final Set<Declaration> inlined,
  final int maxValues,
) {
  late final _ops = function.operations;
  late final _blocks = function.blockTable;
  late final _arguments = function.arguments;
  late final _ends = _LoopEnds(function);

  /// The bodies for the calls of each such object.
  final found = <ValueId, Map<ValueId, _Leaf>>{};

  this {
    // Most new objects are the operand of what takes them as a value. Nothing
    // has to be asked of the calls and paths for those.
    for (final block in function.blocks) {
      if (found.isEmpty && !block.has(.object) && !block.has(.call)) continue;
      for (final (id, op) in block.definitions) {
        switch (op) {
          case NewInstance():
            found[id] = {};
          case ReadField() || IsNull():
            break;
          case WriteField(:final value):
            found.remove(value);
          case StaticCall() when !block.catches(id):
            if (op.signature.returnsReference) {
              final callee = _leaf(op);
              if (callee != null && callee.makes) found[id] = {id: callee};
            }
          default:
            if (found.isEmpty) continue;
            for (final v in op.inputs) {
              found.remove(v);
            }
        }
      }
      if (found.isNotEmpty && block.end.edges.isEmpty) {
        for (final v in block.end.inputs) {
          found.remove(v);
        }
      }
    }
    if (found.isEmpty) return;
    final joined = _alwaysOf(function, found);
    for (final p in joined) {
      found[p] = {};
    }
    for (final block in function.blocks) {
      if (found.isEmpty) return;
      void leave(ValueId v) {
        if (found.containsKey(v) && !_ends.follows(v, block.id)) {
          found.remove(v);
        }
      }

      for (final (id, op) in block.definitions) {
        switch (op) {
          case ReadField() || IsNull():
            break;
          case WriteField(:final receiver, :final value):
            leave(value);
            if (joined.contains(receiver)) found.remove(receiver);
          case StaticCall(:final arguments) when !block.catches(id):
            for (final (i, argument) in arguments.indexed) {
              final uses = found[argument];
              if (uses == null || _ends.follows(argument, block.id)) continue;
              final user = _user(op, i);
              user == null ? found.remove(argument) : uses[id] = user;
            }
          default:
            for (final input in op.inputs) {
              leave(input);
            }
        }
      }
      if (block.end.edges.isEmpty) {
        for (final input in block.end.inputs) {
          leave(input);
        }
      }
      for (final e in block.end.edges) {
        for (final (i, p) in _blocks[e.block]!.parameters.indexed) {
          if (!joined.contains(p)) leave(e.arguments[i]);
        }
      }
    }
    _unite(joined);
  }

  /// What [field] of the new [object] gets, or null if a call or a second write
  /// can change it.
  ValueId? _written(ValueId object, int field) {
    ValueId? written;
    for (final block in function.blocks) {
      for (final (id, op) in block.definitions) {
        switch (op) {
          case StaticCall(:final arguments) when !block.catches(id):
            final callee = _leaf(op);
            if (callee == null) continue;
            for (final (index, changed) in callee.writes) {
              if (changed == field && arguments[index] == object) return null;
            }
          case WriteField(:final receiver, field: final changed, :final value)
              when receiver == object && changed == field:
            if (written != null) return null;
            written = value;
          default:
        }
      }
    }
    return written;
  }

  /// Takes the objects that a block can get for one parameter together, or none
  /// of them if one has to stay.
  void _unite(Set<ValueId> joined) {
    for (var count = -1; count != found.length;) {
      count = found.length;
      for (final p in joined) {
        final all = _arguments[p]!;
        if (found.containsKey(p) && all.every(found.containsKey)) continue;
        found.remove(p);
        for (final v in all) {
          found.remove(v);
        }
      }
    }
    final united = <ValueId, _Leaf>{};
    for (final p in joined) {
      if (!found.containsKey(p)) continue;
      for (final v in [p, ..._arguments[p]!]) {
        united.addAll(found[v]!);
        found[v] = united;
      }
    }
  }

  _Leaf? _leaf(StaticCall call) => inlined.contains(call.target)
      ? null
      : inliner._making(call.target, maxValues);

  /// The body for [call] if that only uses the fields of argument [index].
  _Leaf? _user(StaticCall call, int index) {
    final callee = _leaf(call);
    if (callee == null || callee.uses(index)) return callee;
    final opened = inliner._opened(call.target, maxValues);
    if (opened != null && opened.uses(index)) return opened;
    final resumed = callee.resumed(index);
    if (resumed == null) return null;
    // Only the object holds the activation, and both stay as they are made.
    final activation = _written(call.arguments[index], resumed.field);
    if (activation == null || _ops[activation] is! NewInstance) return null;
    final target = _ops[_written(activation, 0)];
    if (target is! FunctionReference) return null;
    final body = inliner._leaf(target.target);
    if (body == null || !body.uses(0) || body.calls) return null;
    final whole = _Leaf(callee.resuming(resumed.call, target.target, body));
    return whole.uses(index) ? whole : null;
  }
}
