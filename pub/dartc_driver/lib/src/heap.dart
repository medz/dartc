part of '../dartc_driver.dart';

extension on _Codegen {
  /// Only classes with surviving heap allocations need a trace description.
  Map<int, HeapLayout> _heapLayouts(Iterable<MirFunction> functions) => {
    // A String stores its byte count.
    if (general case final general?
        when functions.any((f) => f.callees.contains(stringUtf8)))
      general.narrow: HeapLayout(0, [], stride: 1),
    for (final body in functions)
      for (final block in body.blocks)
        for (final (_, op) in block.definitions)
          for (final (:tag, :fields, :stride) in op.effects.allocates)
            tag: stride == null
                ? HeapLayout(fields, edges[tag]!.strong, weak: edges[tag]!.weak)
                : HeapLayout(0, [], stride: stride),
  };

  /// The words of the variables that [bodies] use. The traced ones come first,
  /// where the collector finds them.
  _Bindings _bindingLayout(Iterable<MirFunction> bodies) {
    final words = bodies.expand((body) => body.bindingWords).toSet();
    final ordered = [
      ...words.where((w) => w.traced),
      ...words.where((w) => !w.traced),
    ];
    return _Bindings(
      {for (final (i, word) in ordered.indexed) word: 8 * i},
      [
        for (final (:getter, :lane, traced: _) in ordered)
          initial[getter]?[lane] ?? (bits: 0, reference: null),
      ],
    );
  }
}

/// What lowering needs to know of calls in a program with a heap.
HeapCalls _heapCalls(Map<Declaration, MirFunction> bodies) => (
  collecting: _collecting(bodies),
  retainingNothing: {
    for (final MapEntry(key: id, value: stored) in storedParameters(
      bodies,
    ).entries)
      if (stored.isEmpty) id,
  },
);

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
    for (final service in const [suspendNative, stringUtf8, copyPayload])
      if (callers.containsKey(service)) service,
    for (final MapEntry(key: id, value: body) in bodies.entries)
      if (body.blocks.any(
        (b) => b.definitions.any(
          (d) => d.$2 is! StaticCall && d.$2.effects.collects,
        ),
      ))
        id,
  ];
  final found = pending.toSet();
  while (pending.isNotEmpty) {
    for (final caller
        in callers[pending.removeLast()] ?? const <Declaration>[]) {
      if (found.add(caller)) pending.add(caller);
    }
  }
  return found;
}
