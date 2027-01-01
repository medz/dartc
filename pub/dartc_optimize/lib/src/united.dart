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
  // Where functions that only pass on call the next one.
  final passing = <Declaration, SourceLine>{};
  // On a cycle a caller comes before what it calls, which can become another.
  Declaration name(Declaration id) {
    var last = id;
    while (equals.containsKey(last)) {
      last = equals[last]!;
    }
    return last;
  }

  SourceLine? within(Declaration id, SourceLine? line) {
    if (passing.isEmpty) return line;
    for (Declaration? at = id; at != null; at = equals[at]) {
      line = passing[at]?.movedInto(at, line) ?? line;
    }
    return line;
  }

  for (final id in order) {
    final body = united[id] = _calling(united[id]!, name, within);
    if (kept.contains(id)) continue;
    final next = _passedOn(body);
    if (next != null && bodies.containsKey(next) && home(next) == home(id)) {
      equals[id] = next;
      passing.addAll(_passedAt(body));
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
    pending.addAll((united[id] = _calling(body, name, within)).callees);
  }
  return {
    for (final id in bodies.keys)
      if (reached.contains(id)) id: united[id]!,
  };
}

/// [body] with the function that [name] gives for each one it names. What
/// [within] gives for a call tells of those that only passed it on.
MirFunction _calling(
  MirFunction body,
  Declaration Function(Declaration) name,
  SourceLine? Function(Declaration, SourceLine?) within,
) => body.callees.any((id) => name(id) != id)
    ? body.withBlocks([
        for (final b in body.blocks)
          b.names ? b.replacing((_, op) => _naming(op, name, within)) : b,
      ])
    : body;

MirOp _naming(
  MirOp op,
  Declaration Function(Declaration) name,
  SourceLine? Function(Declaration, SourceLine?) within,
) => switch (op) {
  _ when op.callees.every((id) => name(id) == id) => op,
  StaticCall o => StaticCall(
    name(o.target),
    o.arguments,
    signature: o.signature,
    writes: o.writes,
    classTag: o.classTag,
    fails: o.fails,
    line: within(o.target, o.line),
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
          StaticCall(
            :final target,
            :final arguments,
            :final signature,
            :final line,
          ),
        ),
      ],
      end: Return(:final value),
    ),
  ]
      // A trace tells of the function that has a call with a line.
      when (line?.isNoted ?? true) &&
          value == id &&
          target != body.declaration &&
          signature == body.signature &&
          arguments.length == parameters.length &&
          arguments.indexed.every((a) => a.$2 == parameters[a.$1]) =>
    target,
  _ => null,
};

/// The line of the call in [body], which only passes on what it gets.
Map<Declaration, SourceLine> _passedAt(MirFunction body) => {
  body.declaration: ?body.blocks.first.definitions.first.$2.sourceLine,
};

/// The body of [first] as it can also run in place of its equal [other].
MirFunction _knownToAll(MirFunction first, MirFunction other) =>
    first.withBlocks([
      for (final (i, b) in first.blocks.indexed)
        _knownToBoth(b, other.blocks[i]),
    ]).atRest;
