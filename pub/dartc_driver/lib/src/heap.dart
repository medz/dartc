part of '../dartc_driver.dart';

bool _allocates(MirFunction body) => body.blocks.any(
  (b) => b.definitions.any(
    (d) => d.$2 is NewInstance && (d.$2 as NewInstance).storage == .heap,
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
