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
    retainingNothing: {
      for (final MapEntry(key: id, value: stored) in storedParameters(
        bodies,
      ).entries)
        if (stored.isEmpty) id,
    },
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
