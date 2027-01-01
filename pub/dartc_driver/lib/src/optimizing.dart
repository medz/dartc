part of '../dartc_driver.dart';

/// How many operations go to an isolate at once. Fewer are done here as soon as
/// a message comes back. A large message needs so much room in one piece that
/// the heap grows for it, however much is free.
const _batchSize = 1 << 6;

/// A program with fewer operations is optimized before isolates start.
const _optimizerSize = 1 << 13;

/// A function with more values is not optimized again for what moved into it.
const _mostRepeated = 1 << 10;

extension _Optimizing on _Codegen {
  /// Optimizes each function after those that it calls. All of a level take in
  /// others before any of it changes, and are finished in their order, so where
  /// and when one is optimized does not matter.
  Future<List<List<Declaration>>> _optimizeAll(
    Iterable<Declaration> roots,
    Map<Declaration, MirFunction> bodies,
    LeafInliner inliner,
    Suspensions suspensions,
    MirFunction Function(MirFunction) split,
  ) async {
    MirFunction inlined(
      MirFunction whole,
      MirFunction Function(MirFunction, {required int maxValues}) inline,
    ) {
      final body = suspensions.expand(whole);
      final next = inline(body, maxValues: _maxInlined);
      if (!identical(next, body)) {
        _verifyMir(next, .libraryOptimization, closed: true);
      }
      return next;
    }

    MirFunction finished(MirFunction whole) {
      final inlined = <Declaration>{};
      for (;;) {
        final next = inliner.inlineAgain(
          whole,
          inlined,
          maxValues: _maxInlined,
        );
        if (identical(next, whole)) break;
        _verifyMir(next, .libraryOptimization, closed: true);
        whole = _optimized(next);
      }
      final rest = suspensions.expand(split(whole));
      // A way into the middle of a loop leaves it nothing to be found by.
      final changed = !identical(rest, whole);
      return changed && rest.dominators.isReducible ? _optimized(rest) : rest;
    }

    final isolates = await _Optimizer.start(bodies.values);
    try {
      final levels = _levels(bodies, roots);
      for (final level in levels) {
        await _optimizeIn(
          isolates,
          level.map((id) => inlined(inliner.bodyOf(id)!, inliner.inline)),
          (body) => inliner.update(finished(body)),
        );
      }
      // A call can have become the only one since its function was finished.
      final live = _references((id) => inliner.bodyOf(id)?.callees, roots),
          small = <Declaration>[];
      for (final id in levels.expand((level) => level)) {
        if (!live.contains(id)) continue;
        final body = inliner.bodyOf(id)!;
        final next = inlined(body, inliner.inlineSole);
        if (identical(next, body)) continue;
        final numbered = numberValues(next);
        inliner.update(numbered);
        if (numbered.valueLimit <= _mostRepeated) small.add(id);
      }
      // What moves is finished too, so there is little left to simplify.
      await _optimizeIn(isolates, [
        for (final id in small)
          if (!inliner.isUnused(id)) inliner.bodyOf(id)!,
      ], inliner.update);
      return levels;
    } finally {
      isolates?.stop();
    }
  }

  /// Gives each of [bodies] to [take] once it is optimized. None of them depends
  /// on another. Isolates start with the first while this one still makes the
  /// rest, and [take] gets them in their order as they come back.
  Future<void> _optimizeIn(
    _Isolates<_Batch, _Batch>? isolates,
    Iterable<MirFunction> bodies,
    void Function(MirFunction) take,
  ) async {
    // There is nothing to overlap with a level of one function.
    if (bodies.length == 1) {
      take(_optimized(bodies.single));
      return;
    }
    final own = <MirFunction>[], read = <MirFunction>[];
    final sent = <int, _Batch>{};
    var first = 0, size = 0;
    for (final body in bodies) {
      final known = readConstantFields(body, _constantField);
      own.add(body);
      read.add(known);
      size += _sizeOf([known]);
      if (isolates != null && size >= _batchSize) {
        isolates.send(sent[first] = _Batch.of(read, first));
        first = read.length;
        size = 0;
      }
    }
    final next = read.toList();
    _simplifyHere(next, first);
    for (final (i, body) in own.indexed) {
      while (sent.containsKey(i)) {
        final made = await isolates!.next();
        sent.remove(made.first)!.open(made, next);
      }
      take(_settled(body, read[i], next[i]));
    }
  }

  MirFunction _optimized(MirFunction body) {
    final read = readConstantFields(body, _constantField);
    return _settled(body, read, _simplified(read));
  }

  /// What [body] becomes if its constants are [read] and then all is [next].
  MirFunction _settled(MirFunction body, MirFunction read, MirFunction next) {
    if (identical(next, body)) return body;
    final numbered = identical(next, read) ? numberValues(read) : next;
    _verifyMir(numbered, .functionOptimization, closed: true);
    return numbered;
  }
}

/// Optimizes [body] by what it tells alone.
MirFunction _simplified(MirFunction body) {
  MirFunction optimized, next = dissolveObjects(body, maxValues: _maxInlined);
  // That a variable always names one object can show only after that. Each
  // further round takes an object away.
  do {
    optimized = next.optimize();
    next = dissolveObjects(optimized, maxValues: _maxInlined);
  } while (!identical(next, optimized));
  return identical(optimized, body) ? body : numberValues(optimized);
}

/// How many operations [bodies] have.
int _sizeOf(Iterable<MirFunction> bodies) => bodies.fold(
  0,
  (sum, body) => body.blocks.fold(sum, (sum, b) => sum + b.definitions.length),
);

/// Optimizes those of [bodies] from [first] on.
void _simplifyHere(List<MirFunction> bodies, int first) {
  var packs = false;
  // Tests are small programs, and an isolate has to make the same of them.
  assert(packs = true);
  while (first < bodies.length) {
    if (packs) {
      final batch = _Batch.of(bodies, first);
      batch.open(batch.simplified, bodies);
      first = batch.end;
    } else {
      bodies[first] = _simplified(bodies[first]);
      first++;
    }
  }
}

/// Functions for an isolate, or what it made of those that it changed. These
/// open with the operations that came with the functions and then their own.
final class _Batch._(
  final int first,
  final List<PackedFunction?> _functions,
  final List<MirOp> _operations,
) {
  /// The functions of [bodies] from [first] on that are enough for one batch.
  factory of(List<MirFunction> bodies, int first) {
    final forms = PackedForms(), functions = <PackedFunction>[];
    var size = 0;
    for (var i = first; i < bodies.length && size < _batchSize; i++) {
      functions.add(forms.pack(bodies[i]));
      size += _sizeOf([bodies[i]]);
    }
    return ._(first, functions, forms.operations);
  }

  /// The place of the first function after these.
  int get end => first + _functions.length;

  /// These functions, none of which stays as it was.
  Iterable<MirFunction> get opened =>
      _functions.map((f) => f!.open(_operations));

  /// These functions and all that they refer to.
  Set<Declaration> get names => {
    for (final function in _functions) function!.declaration,
    for (final op in _operations) ...op.callees,
  };

  /// What this isolate makes of these functions.
  _Batch get simplified {
    PackedForms? forms;
    final next = List<PackedFunction?>.filled(_functions.length, null);
    for (final (i, function) in _functions.indexed) {
      final body = function!.open(_operations), simple = _simplified(body);
      if (identical(simple, body)) continue;
      next[i] = (forms ??= PackedForms(known: _operations)).pack(simple);
    }
    return ._(
      first,
      next,
      forms?.operations.sublist(_operations.length) ?? const [],
    );
  }

  /// Puts what [next] makes of these into [bodies], which they are from.
  void open(_Batch next, List<MirFunction> bodies) {
    final operations = next._operations.isEmpty
        ? _operations
        : [..._operations, ...next._operations];
    for (final (i, function) in next._functions.indexed) {
      if (function == null) continue;
      final place = first + i;
      bodies[place] = function.open(operations, of: bodies[place]);
    }
  }
}

/// Optimizes functions. It knows nothing of the program, so it takes little
/// memory.
final class const _Optimizer() implements _Server<_Batch, _Batch> {
  @override
  _Batch answer(_Batch request) => request.simplified;

  @override
  Null get result => null;

  /// Isolates for a program of [bodies], if it is large enough for them.
  static Future<_Isolates<_Batch, _Batch>?> start(
    Iterable<MirFunction> bodies,
  ) async {
    if (!_hasOthers) return null;
    final count = min(Platform.numberOfProcessors - 1, _mostIsolates);
    if (count < 1 || _sizeOf(bodies) < _optimizerSize) return null;
    return _Isolates.start(count, const _Optimizer());
  }
}

/// The functions that [roots] reach, by how far each is above the functions
/// that call nothing. None calls another of its level, except on a cycle, so
/// all of a level can be optimized before any of them changes for the others.
List<List<Declaration>> _levels(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots,
) {
  final levels = <List<Declaration>>[], places = <Declaration, int>{};
  for (final id in _calleesFirst(bodies, roots)) {
    final place = bodies[id]!.callees.fold(
      0,
      (place, callee) => max(place, (places[callee] ?? -1) + 1),
    );
    places[id] = place;
    if (place == levels.length) levels.add([]);
    levels[place].add(id);
  }
  return levels;
}

/// The functions that [roots] reach. Each follows its callees, except on a
/// cycle.
List<Declaration> _calleesFirst(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots,
) {
  final order = <Declaration>[], seen = <Declaration>{};
  Iterator<Declaration> callees(Declaration id) =>
      bodies[id]!.callees.where(bodies.containsKey).iterator;
  for (final root in roots) {
    if (!seen.add(root)) continue;
    final path = [(root, callees(root))];
    while (path.isNotEmpty) {
      final (id, rest) = path.last;
      if (!rest.moveNext()) {
        order.add(id);
        path.removeLast();
      } else if (seen.add(rest.current)) {
        path.add((rest.current, callees(rest.current)));
      }
    }
  }
  return order;
}
