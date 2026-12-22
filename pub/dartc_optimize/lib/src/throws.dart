part of '../dartc_optimize.dart';

/// Keeps a handler only at a call that can throw. A call throws if it can
/// reach [throwObject] without a handler in between, or runs a function that
/// a value names. If nothing in the program catches, each throw reports
/// its value at once, since no code would run in between.
///
/// [Throw](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L11747-L11790)
Map<Declaration, MirFunction> settleThrows(
  Map<Declaration, MirFunction> bodies,
) {
  final catches = bodies.values.any((f) => f.blocks.any((b) => b.end is Catch));
  final throws = catches ? _throwing(bodies) : const <Declaration>{};
  return {
    for (final MapEntry(key: id, value: body) in bodies.entries)
      id: _settled(body, throws),
  };
}

/// No exception crosses a frame of C.
bool _mayThrow(MirOp op, Set<Declaration> throwing) =>
    op is StaticCall ? throwing.contains(op.target) : op is Invoke;

/// The set only grows, so the iteration ends.
Set<Declaration> _throwing(Map<Declaration, MirFunction> bodies) {
  final found = {throwObject};
  bool throws(MirFunction body) => body.blocks.any(
    (b) => b.definitions.any((d) => !b.catches(d.$1) && _mayThrow(d.$2, found)),
  );
  for (var changed = true; changed;) {
    changed = false;
    for (final MapEntry(key: id, value: body) in bodies.entries) {
      if (!found.contains(id) && throws(body)) changed = found.add(id);
    }
  }
  return found;
}

MirFunction _settled(MirFunction body, Set<Declaration> throwing) {
  if (throwing.isEmpty && !body.callees.contains(throwObject)) return body;
  MirOp report(MirOp op) => switch (op) {
    StaticCall(target: throwObject, :final arguments, :final signature)
        when throwing.isEmpty =>
      StaticCall(uncaughtObject, arguments, signature: signature),
    _ => op,
  };
  return body.withBlocks(
    _reachable([
      for (final b in body.blocks)
        BasicBlock(
          b.id,
          b.parameters,
          [for (final (id, op) in b.definitions) (id, report(op))],
          switch (b.end) {
            Catch(:final next)
                when !_mayThrow(b.definitions.last.$2, throwing) =>
              Jump(next),
            final end => end,
          },
          cold: b.cold,
        ),
    ]),
  );
}
