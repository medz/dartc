part of '../dartc_driver.dart';

bool _allocates(MirFunction body) => body.blocks.any(
  (b) => b.definitions.any((d) => d.$2.heapAllocation != null),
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

int _heapCallBytes(MirFunction body, Map<Declaration, int> frames) {
  if (!_usesHeap(body)) return 0;
  if (!_allocates(body)) return frames[rememberStore]!;
  return body.blocks.any((b) => b.definitions.any((d) => d.$2 is NewByteList))
      ? frames[allocateBytes]!
      : frames[allocateObject]!;
}

/// Only classes with surviving heap allocations need a trace description.
Map<int, HeapLayout> _heapLayouts(
  Iterable<MirFunction> functions,
  Map<int, InstanceEdges> references,
) => {
  for (final body in functions)
    for (final block in body.blocks)
      for (final (_, op) in block.definitions)
        if (op.heapAllocation case (:final tag, :final fields))
          tag: op is NewByteList
              ? HeapLayout(0, [], stride: 1)
              : HeapLayout(
                  fields,
                  references[tag]!.strong,
                  weak: references[tag]!.weak,
                ),
};

/// What lowering needs to know of calls in a program with a heap.
HeapCalls _heapCalls(
  Map<Declaration, MirFunction> bodies, {
  Iterable<Declaration> imports = const [],
}) {
  final calls = (
    collecting: _collecting(bodies, imports),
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
Set<Declaration> _collecting(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> imports,
) {
  final callers = <Declaration, List<Declaration>>{};
  for (final MapEntry(key: id, value: body) in bodies.entries) {
    for (final callee in body.callees) {
      (callers[callee] ??= []).add(id);
    }
  }
  final pending = [
    // The call itself needs a map as well as the callers of this body.
    ...imports.where(callers.containsKey),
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
