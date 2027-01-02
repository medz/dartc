part of '../dartc_lowering.dart';

/// Objects that are garbage as soon as a stretch of calls ends are given
/// back by rewinding within the current grant. A refill may have put
/// the unused part of an earlier grant back on a free list.
extension MirRegions on MirFunction {
  /// First and last instruction of each stretch, by block. Only calls
  /// that retain nothing and scalar operations may intervene.
  Map<BlockId, Map<int, int>> regions(HeapCalls calls) {
    if (calls.collecting.isEmpty || calls.retainingNothing.isEmpty) {
      return const {};
    }
    final last = _localResults();
    return {
      for (final b in blocks)
        if (_blockRegions(b, calls, last) case final spans
            when spans.isNotEmpty)
          b.id: spans,
    };
  }

  /// The last use of each reference result confined to its defining block.
  /// A use on an edge or in another block permanently removes the result.
  Map<ValueId, (BlockId, int)> _localResults() {
    final last = {
      for (final b in blocks)
        for (final (i, (id, op)) in b.definitions.indexed)
          if (op is StaticCall && op.signature.returnsReference) id: (b.id, i),
    };
    for (final b in blocks) {
      if (last.isEmpty) break;
      for (final (i, (_, op)) in b.definitions.indexed) {
        for (final v in op.inputs) {
          if (last[v] case (final owner, _)) {
            if (owner == b.id) {
              last[v] = (owner, i);
            } else {
              last.remove(v);
            }
          }
        }
      }
      for (final input in b.end.inputs) {
        last.remove(input);
      }
    }
    return last;
  }
}

Map<int, int> _blockRegions(
  BasicBlock<MirOp> block,
  HeapCalls calls,
  Map<ValueId, (BlockId, int)> last,
) {
  final regions = <int, int>{};
  int? start;
  var end = 0;
  for (final (i, (id, op)) in block.definitions.indexed) {
    final call = switch (op) {
      StaticCall(:final target, :final signature)
          when calls.retainingNothing.contains(target) &&
              !signature.returnsLanes =>
        op,
      _ => null,
    };
    final scalar = switch (op) {
      IntLiteral() || NullLiteral() || IntAdd() || IntSubtract() => true,
      IntMultiply() || IntLess() || WordEquals() || IsNull() => true,
      _ => false,
    };
    if (call == null && !scalar) {
      start = null;
      continue;
    }
    if (start == null) {
      if (call == null || !calls.collecting.contains(call.target)) continue;
      start = end = i;
    }
    // The latest use bounds every result made so far. An escaping
    // result keeps the stretch open past the last instruction.
    if (call != null && call.signature.returnsReference) {
      final use = last[id]?.$2 ?? block.definitions.length;
      if (use > end) end = use;
    }
    if (i == end) {
      // Nothing can follow a caught call in its block.
      if (!block.catches(id)) regions[start] = i;
      start = null;
    }
  }
  return regions;
}

typedef _Mark = ({ValueId cursor, ValueId grant});

extension on _Lowering {
  _Mark _mark() {
    final heap = _heapBase ?? _add(DataAddress(heapState));
    return (
      cursor: _add(LoadWord(heap, .word, youngCursor)),
      grant: _add(LoadWord(heap, .word, youngGrant)),
    );
  }

  /// After a collection a remembered owner may still point into the
  /// new grant. A refill can also put the old suffix on the free list.
  _Mark _release(_Mark mark) {
    final heap = _heapBase ?? _add(DataAddress(heapState));
    final grant = _add(LoadWord(heap, .word, youngGrant));
    final current = _add(LoadWord(heap, .word, youngCursor));
    final same = _add(EqualI64(mark.grant, grant));
    final cursor = _add(SelectI64(same, mark.cursor, current));
    _add(StoreWord(heap, cursor, .word, youngCursor));
    return (cursor: cursor, grant: grant);
  }
}

/// The parameters each function may store references into, for the functions
/// that store references only into objects they allocate and into those
/// parameters, write no library variable, call no closure and no C that can
/// call back, and call only such functions with what they may store into for
/// the parameters those store into. A function that stores into none retains
/// nothing it allocates: once a call to it returns, what it allocated is
/// reachable only from its result.
Map<Declaration, Set<int>> storedParameters(
  Map<Declaration, MirFunction> bodies,
) {
  // The parameters each function may store references into. Sets only grow
  // and functions only leave, so the iteration ends.
  final writes = {
    for (final MapEntry(key: id, value: body) in bodies.entries)
      if (!body.signature.returnsLanes) id: <int>{},
  };
  for (var changed = true; changed;) {
    changed = false;
    for (final id in [...writes.keys]) {
      final stored = _storedParameters(bodies[id]!, writes);
      if (stored == null) {
        writes.remove(id);
        changed = true;
      } else if (stored.length != writes[id]!.length) {
        writes[id] = stored;
        changed = true;
      }
    }
  }
  return writes;
}

/// The parameters [body] stores references into, given what its callees
/// store into, or null if it stores into anything else.
Set<int>? _storedParameters(
  MirFunction body,
  Map<Declaration, Set<int>> writes,
) {
  if (body.has(.invocation)) return null;
  late final fresh = {
    for (final block in body.blocks)
      for (final (id, op) in block.definitions)
        if (op is NewInstance || op.effects.allocates.isNotEmpty) id,
  };
  final stored = <int>{};
  bool into(ValueId object) {
    if (fresh.contains(object)) return true;
    final i = body.parameters.indexOf(object);
    return i >= 0 && stored.add(i) | true;
  }

  for (final block in body.blocks) {
    for (final (_, op) in block.definitions) {
      final kept = switch (op) {
        WriteBinding() => false,
        ForeignCall(:final record) => record == null,
        WriteField(:final receiver, reference: true) ||
        WriteElement(array: final receiver, reference: true) ||
        MoveElements(to: final receiver, reference: true) => into(receiver),
        GrowArray(:final array) => into(array),
        StaticCall(:final target, :final arguments) =>
          writes[target]?.every((j) => into(arguments[j])) ?? false,
        _ => true,
      };
      if (!kept) return null;
    }
  }
  return stored;
}
