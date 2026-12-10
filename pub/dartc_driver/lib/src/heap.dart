part of '../dartc_driver.dart';

bool _allocates(MirFunction body) => body.blocks.any(
  (b) => b.definitions.any(
    (d) => d.$2 is NewInstance && (d.$2 as NewInstance).storage == .heap,
  ),
);

/// Whether a body allocates or stores a reference, which may remember the
/// receiver.
bool _usesHeap(MirFunction body) =>
    _allocates(body) ||
    body.blocks.any(
      (b) => b.definitions.any(
        (d) => d.$2 is WriteField && (d.$2 as WriteField).reference,
      ),
    );

/// The heap objects that each function allocates.
Map<Declaration, List<({int tag, int fields})>> _heapObjects(
  Map<Declaration, MirFunction> bodies,
) => {
  for (final MapEntry(key: id, value: body) in bodies.entries)
    if (_allocates(body))
      id: [
        for (final block in body.blocks)
          for (final (_, op) in block.definitions)
            if (op case NewInstance(
              :final classTag?,
              :final fields,
              storage: .heap,
            ))
              (tag: classTag, fields: fields),
      ],
};

/// The size and reference fields of each object allocated on the heap.
Map<int, HeapLayout> _heapLayouts(
  Map<Declaration, List<({int tag, int fields})>> heap,
  Map<int, List<int>> references,
) => {
  for (final objects in heap.values)
    for (final o in objects)
      o.tag: (words: objectWords(o.fields), references: references[o.tag]!),
};

/// What lowering needs to know of calls in a program with a heap.
HeapCalls _heapCalls(Map<Declaration, MirFunction> bodies) {
  final calls = (
    collecting: _collecting(bodies),
    retainingNothing: _retainingNothing(bodies),
    givingBack: <Declaration>{},
  );
  // A function joins once its callees have, so the set only grows.
  final giving = calls.givingBack;
  for (var before = -1; before != giving.length;) {
    before = giving.length;
    for (final MapEntry(key: id, value: body) in bodies.entries) {
      if (!giving.contains(id) && body.givesBack(calls, giving)) giving.add(id);
    }
  }
  return calls;
}

/// The functions that retain nothing they allocate: they store references
/// only into objects they allocate, write no library variable and no record
/// of their caller, and call only functions that store into objects passed
/// to them only when those are objects the caller allocated. Once a call to
/// one returns, what it allocated is reachable only from its result.
Set<Declaration> _retainingNothing(Map<Declaration, MirFunction> bodies) {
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
  return {
    for (final MapEntry(key: id, value: stored) in writes.entries)
      if (stored.isEmpty) id,
  };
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

/// The functions whose calls can reach the collector: those that allocate
/// on the heap or call through a closure, and their callers. Adding callers
/// only grows the set, so the iteration ends.
Set<Declaration> _collecting(Map<Declaration, MirFunction> bodies) {
  final callers = <Declaration, List<Declaration>>{};
  for (final MapEntry(key: id, value: body) in bodies.entries) {
    for (final callee in body.callees) {
      (callers[callee] ??= []).add(id);
    }
  }
  final pending = [
    for (final MapEntry(key: id, value: body) in bodies.entries)
      if (_allocates(body) ||
          body.blocks.any((b) => b.definitions.any((d) => d.$2 is Invoke)))
        id,
  ];
  final found = pending.toSet();
  while (pending.isNotEmpty) {
    for (final caller in callers[pending.removeLast()] ?? const []) {
      if (found.add(caller)) pending.add(caller);
    }
  }
  return found;
}
