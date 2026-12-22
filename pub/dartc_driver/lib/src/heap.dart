part of '../dartc_driver.dart';

bool _allocates(MirFunction body) =>
    body.blocks.any((b) => b.definitions.any((d) => d.$2.allocates));

/// Only classes with surviving heap allocations need a trace description.
Map<int, HeapLayout> _heapLayouts(
  Iterable<MirFunction> functions,
  Map<int, InstanceEdges> references, [
  GeneralTags? general,
]) => {
  // Both String widths store their byte count. A slice keeps the width
  // of its source even when all the units in the slice would fit a byte.
  if (general != null &&
      functions.any((f) => f.callees.any(allocatingStringServices.contains)))
    general.narrow: HeapLayout(0, [], stride: 1),
  if (general != null && functions.any((f) => f.callees.contains(sliceString)))
    general.wide: HeapLayout(0, [], stride: 1),
  for (final body in functions)
    for (final block in body.blocks)
      for (final (_, op) in block.definitions)
        if (op case JoinStrings(:final tags)) ...{
          tags.narrow: HeapLayout(0, [], stride: 1),
          tags.wide: HeapLayout(0, [], stride: 1),
        } else if (op.heapAllocation case (:final tag, :final fields))
          tag: switch (op) {
            NewArray(reference: true) ||
            ExtendArray(reference: true) => HeapLayout(0, [], stride: 8),
            NewArray() ||
            ExtendArray() ||
            NewByteList() => HeapLayout(0, [], stride: 1),
            _ => HeapLayout(
              fields,
              references[tag]!.strong,
              weak: references[tag]!.weak,
            ),
          },
};

/// What lowering needs to know of calls in a program with a heap.
HeapCalls _heapCalls(
  Map<Declaration, MirFunction> bodies, {
  Iterable<Declaration> imports = const [],
}) {
  return (
    collecting: _collecting(bodies, imports),
    retainingNothing: {
      for (final MapEntry(key: id, value: stored) in storedParameters(
        bodies,
      ).entries)
        if (stored.isEmpty) id,
    },
  );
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
    if (callers.containsKey(suspendNative)) suspendNative,
    if (callers.containsKey(updateProperty)) updateProperty,
    ...allocatingStringServices.where(callers.containsKey),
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
