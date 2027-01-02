part of '../dartc_driver.dart';

extension on _Codegen {
  /// Only classes with surviving heap allocations need a trace description.
  Map<int, HeapLayout> _heapLayouts(Iterable<MirFunction> functions) => {
    for (final body in functions)
      for (final block in body.blocks)
        if (block.collects)
          for (final (_, op) in block.definitions)
            for (final shape in op.effects.allocates)
              shape.tag: _layoutOf(shape, edges),
  };

  /// The words of the variables that [bodies] use. The traced ones come first,
  /// where the collector finds them.
  _Bindings _bindingLayout(Iterable<MirFunction> bodies) {
    final words = {for (final body in bodies) ...body.bindingWords};
    final ordered = [
      ...words.where((w) => w.traced),
      ...words.where((w) => !w.traced),
    ];
    return _Bindings(
      {for (final (i, word) in ordered.indexed) word: 8 * i},
      [
        for (final BindingWord(:getter, :lane) in ordered)
          initial[getter]?[lane] ?? (bits: 0, reference: null),
      ],
      traced: words.where((w) => w.traced).length,
    );
  }
}

/// How the collector goes through objects of a [shape] whose classes have these
/// [edges].
HeapLayout _layoutOf(HeapShape shape, Map<int, InstanceEdges> edges) {
  final HeapShape(:tag, :fields, :stride) = shape;
  if (stride != null) return HeapLayout(0, [], stride: stride);
  final (:strong, :weak) = edges[tag]!;
  return HeapLayout(fields, strong, weak: weak);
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
  bool collects((ValueId, MirOp) d) =>
      d.$2 is! StaticCall && d.$2.effects.collects;
  assert(
    bodies.values.every(
      (body) =>
          body.blocks.every((b) => b.collects || !b.definitions.any(collects)),
    ),
  );
  final callers = <Declaration, List<Declaration>>{};
  for (final MapEntry(key: id, value: body) in bodies.entries) {
    for (final callee in body.callees) {
      (callers[callee] ??= []).add(id);
    }
  }
  final pending = [
    for (final MapEntry(key: id, value: body) in bodies.entries)
      for (final b in body.blocks)
        if (b.collects && b.definitions.any(collects)) id,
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
