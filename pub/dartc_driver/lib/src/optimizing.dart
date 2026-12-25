part of '../dartc_driver.dart';

/// How many operations go to an isolate at once. Fewer are done here as soon as
/// a message comes back.
const _batchSize = 1 << 9;

/// A program with fewer operations is optimized before isolates start.
const _optimizerSize = 1 << 15;

extension _Optimizing on _Codegen {
  /// Optimizes each function after those that it calls. All of a level see the
  /// same bodies of others, so where and when one is optimized does not matter.
  Future<void> _optimizeAll(
    Iterable<Declaration> roots,
    Map<Declaration, MirFunction> bodies,
    LeafInliner inliner,
    Suspensions suspensions,
    MirFunction Function(MirFunction) split,
  ) async {
    MirFunction inlined(MirFunction whole) {
      final body = suspensions.expand(whole);
      final next = inliner.inline(body, maxValues: _maxInlined);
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

    final optimizers = await _Optimizers.start(bodies.values);
    try {
      final levels = _levels(bodies, roots);
      for (final level in levels) {
        final next = await _optimizedIn(
          optimizers,
          level.map((id) => inlined(inliner.bodyOf(id)!)),
          finished,
        );
        next.forEach(inliner.update);
      }
      // A call can have become the only one since its function was finished.
      final live = _references(inliner.bodyOf, roots);
      for (final level in levels) {
        final again = [
          for (final id in level)
            if (live.contains(id))
              if (inliner.bodyOf(id)! case final body
                  when inliner.hasSoleCall(body))
                if (inlined(body) case final next when !identical(next, body))
                  next,
        ];
        if (again.isEmpty) continue;
        final next = await _optimizedIn(optimizers, again, (body) => body);
        next.forEach(inliner.update);
      }
    } finally {
      optimizers?.stop();
    }
  }

  /// What [finish] makes of each of [bodies] once it is optimized. None of them
  /// depends on another. Isolates start with the first while this one still
  /// makes the rest, and it finishes them in their order as they come back.
  Future<List<MirFunction>> _optimizedIn(
    _Optimizers? optimizers,
    Iterable<MirFunction> bodies,
    MirFunction Function(MirFunction) finish,
  ) async {
    final own = <MirFunction>[], read = <MirFunction>[];
    var first = 0, size = 0;
    for (final body in bodies) {
      final known = readConstantFields(body, _constantField);
      own.add(body);
      read.add(known);
      size += _sizeOf([known]);
      if (optimizers != null && size >= _batchSize) {
        optimizers.send(_Batch.of(read, first));
        first = read.length;
        size = 0;
      }
    }
    final next = read.toList();
    _simplifyHere(next, first);
    final finished = <MirFunction>[];
    for (final (i, body) in own.indexed) {
      if (optimizers != null && optimizers.has(i)) {
        await optimizers.returned(i, next);
      }
      finished.add(finish(_settled(body, read[i], next[i])));
    }
    return finished;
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

  /// What this isolate makes of these functions.
  _Batch get simplified {
    final forms = PackedForms(_operations);
    final next = <PackedFunction?>[];
    for (final function in _functions) {
      final body = function!.open(_operations), simple = _simplified(body);
      next.add(identical(simple, body) ? null : forms.pack(simple));
    }
    return ._(first, next, forms.operations.sublist(_operations.length));
  }

  /// Puts what [next] makes of these into [bodies], which they are from.
  void open(_Batch next, List<MirFunction> bodies) {
    final operations = [..._operations, ...next._operations];
    for (final (i, function) in next._functions.indexed) {
      if (function == null) continue;
      final place = first + i;
      bodies[place] = function.open(operations, of: bodies[place]);
    }
  }
}

/// Isolates that optimize functions. They know nothing of the program, so each
/// takes little memory.
final class _Optimizers._(final int _count) {
  final _port = ReceivePort(), _isolates = <SendPort>[];

  /// What has not come back yet, by the place of its first function.
  final _sent = <int, _Batch>{};
  late final _replies = StreamIterator<Object?>(_port);
  late final Future<void> _served;

  /// The isolates for a program of [bodies], if it is large enough for them.
  static Future<_Optimizers?> start(Iterable<MirFunction> bodies) async {
    final count = min(Platform.numberOfProcessors - 1, _mostIsolates);
    if (count < 1 || _sizeOf(bodies) < _optimizerSize) return null;
    final optimizers = _Optimizers._(count);
    await optimizers._start();
    return optimizers;
  }

  Future<void> _start() async {
    _served = Future.wait([
      for (var i = 0; i < _count; i++) _serve(_port.sendPort),
    ]);
    // No more come from an isolate that failed.
    unawaited(_served.then((_) {}, onError: (_) => _port.close()));
    while (_isolates.length < _count) {
      _isolates.add(await _next() as SendPort);
    }
  }

  void stop() {
    for (final isolate in _isolates) {
      isolate.send(null);
    }
    _port.close();
  }

  Future<Object?> _next() async {
    // Without another one, this tells why.
    if (!await _replies.moveNext()) await _served;
    return _replies.current;
  }

  /// This has nothing around it that would go to the isolate too.
  static Future<void> _serve(SendPort replies) => Isolate.run(() async {
    final work = ReceivePort();
    replies.send(work.sendPort);
    await for (final batch in work.cast<_Batch?>()) {
      if (batch == null) break;
      replies.send(batch.simplified);
    }
  });

  void send(_Batch batch) {
    _isolates[_sent.length % _count].send(batch);
    _sent[batch.first] = batch;
  }

  /// Whether what was sent from [place] on has not come back.
  bool has(int place) => _sent.containsKey(place);

  /// Waits for what was sent from [place] on, and puts what comes back into
  /// [bodies].
  Future<void> returned(int place, List<MirFunction> bodies) async {
    while (has(place)) {
      final reply = await _next() as _Batch;
      _sent.remove(reply.first)!.open(reply, bodies);
    }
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
