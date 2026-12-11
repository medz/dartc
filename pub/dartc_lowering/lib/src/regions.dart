part of '../dartc_lowering.dart';

/// Objects that are garbage as soon as a stretch of calls ends are given
/// back then, by moving the cursor and limit back to where they were. No
/// object moves. When a collection runs during the stretch, what was
/// allocated after it was allocated in the stretch and is unmarked, so they
/// go back to the hole that collection left instead.
extension MirRegions on MirFunction {
  /// For each block, the stretches of its definitions, by first and last
  /// index, after which nothing allocated since the first is reachable.
  /// Each starts at a call that can allocate, holds only calls that retain
  /// nothing they allocate and operations on scalars, and ends once no
  /// reference made in it is used again. A stretch whose calls all give back
  /// what they allocate needs nothing given back.
  Map<BlockId, Map<int, int>> regions(HeapCalls calls) {
    final outliving = _outliving();
    return {
      for (final block in blocks)
        block.id: _blockRegions(block, calls, outliving),
    };
  }

  /// Whether every allocation lies in a stretch or is a call to a function
  /// in [givingBack], so that a call to this function leaves the cursor and
  /// limit where it found them, or where a collection during it left them.
  bool givesBack(HeapCalls calls, Set<Declaration> givingBack) {
    if (signature.returnsReference || signature.carriesRecords) return false;
    final regions = this.regions(calls);
    return blocks.every((block) {
      final stretches = regions[block.id]!;
      bool within(int i) =>
          stretches.entries.any((s) => s.key <= i && i <= s.value);
      return block.definitions.indexed.every(
        (d) => switch (d.$2.$2) {
          NewInstance(storage: .heap) || Invoke() => within(d.$1),
          StaticCall(:final target) =>
            !calls.collecting.contains(target) ||
                givingBack.contains(target) ||
                within(d.$1),
          _ => true,
        },
      );
    });
  }

  /// Values used outside the block that defines them, or by its transfer.
  Set<ValueId> _outliving() {
    final outliving = <ValueId>{};
    for (final block in blocks) {
      final local = {
        ...block.parameters,
        for (final (id, _) in block.definitions) id,
      };
      for (final (_, op) in block.definitions) {
        outliving.addAll(mirInputs(op).where((v) => !local.contains(v)));
      }
      outliving.addAll([
        ...switch (block.end) {
          Return(:final value) => [value],
          Branch(:final condition) => [condition],
          Jump() => const <ValueId>[],
        },
        for (final edge in block.end.edges) ...edge.arguments,
      ]);
    }
    return outliving;
  }
}

Map<int, int> _blockRegions(
  BasicBlock<MirOp> block,
  HeapCalls calls,
  Set<ValueId> outliving,
) {
  final last = <ValueId, int>{};
  for (final (i, (_, op)) in block.definitions.indexed) {
    for (final input in mirInputs(op)) {
      last[input] = i;
    }
  }
  final regions = <int, int>{}, made = <ValueId>{};
  int? start;
  var needed = false;
  for (final (i, (id, op)) in block.definitions.indexed) {
    final call = switch (op) {
      StaticCall(:final target, :final signature)
          when calls.retainingNothing.contains(target) &&
              !signature.carriesRecords =>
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
      made.clear();
      continue;
    }
    final allocates = call != null && calls.collecting.contains(call.target);
    if (start == null) {
      if (!allocates) continue;
      (start, needed) = (i, false);
    }
    needed |= allocates && !calls.givingBack.contains(call.target);
    if (call != null && call.signature.returnsReference) made.add(id);
    if (made.every((v) => !outliving.contains(v) && (last[v] ?? i) <= i)) {
      if (needed) regions[start] = i;
      start = null;
      made.clear();
    }
  }
  return regions;
}

/// The cursor and limit where a region starts, and the count of collections
/// then.
typedef _Mark = ({ValueId cursor, ValueId limit, ValueId epoch});

extension on _Lowering {
  _Mark _mark() {
    final heap = _add(DataAddress(heapState, pageStart: true));
    return (
      cursor: _add(LoadWord(heap, .word, youngCursor)),
      limit: _add(LoadWord(heap, .word, youngLimit)),
      epoch: _add(LoadWord(heap, .word, youngEpoch)),
    );
  }

  /// Moves the cursor and limit back to [mark], or to where the last
  /// collection left them if one has run since: everything allocated after
  /// that was allocated in the region and is dead and unmarked.
  void _release(_Mark mark) {
    final heap = _add(DataAddress(heapState, pageStart: true));
    final epoch = _add(LoadWord(heap, .word, youngEpoch));
    final fresh = [
      for (final word in [0, 8]) _add(LoadWord(heap, .word, youngFresh + word)),
    ];
    final kept = [
      for (final (i, value) in [mark.cursor, mark.limit].indexed)
        _add(SelectI64(_add(EqualI64(mark.epoch, epoch)), value, fresh[i])),
    ];
    for (final (i, value) in kept.indexed) {
      _add(StoreWord(heap, value, .word, youngCursor + 8 * i));
    }
  }
}

/// The parameters each function may store references into, for the functions
/// that store references only into objects they allocate and into those
/// parameters, write no library variable, call no closure, and call only such
/// functions with what they may store into for the parameters those store
/// into. A function that stores into none retains nothing it allocates: once
/// a call to it returns, what it allocated is reachable only from its result.
/// `formal/lean/dartc/optimize/regions.lean` proves what that means.
Map<Declaration, Set<int>> storedParameters(
  Map<Declaration, MirFunction> bodies,
) {
  // The parameters each function may store references into. Sets only grow
  // and functions only leave, so the iteration ends.
  final writes = {
    for (final MapEntry(key: id, value: body) in bodies.entries)
      if (!body.signature.carriesRecords) id: <int>{},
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
  final fresh = {
    for (final block in body.blocks)
      for (final (id, op) in block.definitions)
        if (op is NewInstance) id,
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
        Invoke() || WriteBinding() => false,
        WriteField(:final receiver, reference: true) => into(receiver),
        StaticCall(:final target, :final arguments) =>
          writes[target]?.every((j) => into(arguments[j])) ?? false,
        _ => true,
      };
      if (!kept) return null;
    }
  }
  return stored;
}
