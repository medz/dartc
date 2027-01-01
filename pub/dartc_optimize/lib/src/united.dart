part of '../dartc_optimize.dart';

/// The [bodies] that [roots] reach once equal functions are one, and a call to
/// a function that only passes it on goes to the next. Each of [order] follows
/// what it calls, except on a cycle. Later phases ask for the [known] by name,
/// and only functions with the same [home] stand for each other.
Map<Declaration, MirFunction> uniteEqual(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> order, {
  required Iterable<Declaration> roots,
  required Set<Declaration> known,
  required Object? Function(Declaration) home,
}) {
  final kept = {...known, ...roots, ..._activated(bodies.values)};
  final united = {...bodies};
  final forms = _FirstOfForm((id) => united[id], home);
  final equals = <Declaration, Declaration>{};
  // The line of the call of each function that only passes its call on.
  final passing = <Declaration, SourceLine>{};
  // On a cycle a caller comes before what it calls, which can become another.
  Declaration name(Declaration id) {
    var last = id;
    while (equals.containsKey(last)) {
      last = equals[last]!;
    }
    return last;
  }

  SourceLine? through(StaticCall call) => passing.isEmpty
      ? call.line
      : _through(call.target, name(call.target), call.line, equals, passing);

  for (final id in order) {
    final body = united[id] = _calling(united[id]!, name, through);
    if (kept.contains(id)) continue;
    final next = _passedOn(body);
    if (next != null && bodies.containsKey(next) && home(next) == home(id)) {
      equals[id] = next;
      if (_passedLine(body) case final line?) passing[id] = line;
      continue;
    }
    final first = forms.of(body);
    if (first == id) continue;
    united[first] = _knownToAll(united[first]!, body);
    equals[id] = first;
  }
  final reached = <Declaration>{}, pending = [...roots];
  while (pending.isNotEmpty) {
    final id = pending.removeLast(), body = united[id];
    if (body == null || !reached.add(id)) continue;
    pending.addAll((united[id] = _calling(body, name, through)).callees);
  }
  return {
    for (final id in bodies.keys)
      if (reached.contains(id)) id: united[id]!,
  };
}

/// [body] with the function that [name] gives for each one it names, and the
/// line that [through] gives for each call of one.
MirFunction _calling(
  MirFunction body,
  Declaration Function(Declaration) name, [
  SourceLine? Function(StaticCall)? through,
]) => body.callees.any((id) => name(id) != id)
    ? body.withBlocks([
        for (final b in body.blocks)
          b.names ? b.replacing((_, op) => _naming(op, name, through)) : b,
      ])
    : body;

/// The line of a call of [target] once it goes to [to], which [equals] leads to
/// from there. The functions that only passed it on are still in its trace.
SourceLine? _through(
  Declaration target,
  Declaration to,
  SourceLine? line,
  Map<Declaration, Declaration> equals,
  Map<Declaration, SourceLine> passing,
) {
  for (var id = target; id != to; id = equals[id]!) {
    if (passing[id] case final inner?) line = inner.movedInto(id, line);
  }
  return line;
}

/// The line of the call in a body that [_passedOn] names a function for.
SourceLine? _passedLine(MirFunction body) =>
    body.blocks.first.definitions.single.$2.sourceLine;

MirOp _naming(
  MirOp op,
  Declaration Function(Declaration) name, [
  SourceLine? Function(StaticCall)? through,
]) => switch (op) {
  _ when op.callees.every((id) => name(id) == id) => op,
  StaticCall o => StaticCall(
    name(o.target),
    o.arguments,
    signature: o.signature,
    writes: o.writes,
    classTag: o.classTag,
    fails: o.fails,
    line: through == null ? o.line : through(o),
  ),
  FunctionReference(:final target) => FunctionReference(name(target)),
  SelectedFunction(:final index, :final table) => SelectedFunction(
    index,
    name(table),
  ),
  SelectedConstant(:final index, :final table) => SelectedConstant(
    index,
    name(table),
  ),
  FunctionTable(:final places, :final targets) => FunctionTable(
    places,
    targets.map(name),
  ),
  _ => op,
};

/// Functions of [bodies] that the word of an activation names.
Set<Declaration> _activated(Iterable<MirFunction> bodies) => {
  for (final body in bodies)
    for (final b in body.blocks)
      if (b.has(.activation))
        for (final (_, op) in b.definitions)
          if (op is Activate) op.target,
};

/// The function that [body] only calls with its own parameters.
Declaration? _passedOn(MirFunction body) => switch (body.blocks) {
  [
    BasicBlock(
      :final parameters,
      definitions: [
        (
          final id,
          StaticCall(:final target, :final arguments, :final signature),
        ),
      ],
      end: Return(:final value),
    ),
  ]
      when value == id &&
          target != body.declaration &&
          signature == body.signature &&
          arguments.length == parameters.length &&
          arguments.indexed.every((a) => a.$2 == parameters[a.$1]) =>
    target,
  _ => null,
};

/// The body of [first] as it can also run in place of its equal [other].
MirFunction _knownToAll(MirFunction first, MirFunction other) =>
    first.withBlocks([
      for (final (i, b) in first.blocks.indexed)
        _knownToBoth(b, other.blocks[i]),
    ]).atRest;
