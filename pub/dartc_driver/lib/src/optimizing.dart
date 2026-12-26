part of '../dartc_driver.dart';

/// How many operations go to an isolate at once. A level with fewer than twice
/// as many is done sooner than any message comes back.
const _batchSize = 1 << 8;

/// A program with fewer operations is optimized before isolates start.
const _optimizerSize = 1 << 15;

/// A function with more values is not optimized again for what moved into it.
const _mostRepeated = 1 << 10;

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

    final optimizers = await _Optimizers.start(bodies.values);
    try {
      final levels = _levels(bodies, roots);
      for (final level in levels) {
        final next = await _optimizedIn(
          optimizers,
          level.map((id) => inlined(inliner.bodyOf(id)!, inliner.inline)),
          finished,
        );
        next.forEach(inliner.update);
      }
      // A call can have become the only one since its function was finished.
      final live = _references(inliner.bodyOf, roots), small = <Declaration>[];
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
      final again = await _optimizedIn(optimizers, [
        for (final id in small)
          if (!inliner.isUnused(id)) inliner.bodyOf(id)!,
      ], (body) => body);
      again.forEach(inliner.update);
    } finally {
      optimizers?.stop();
    }
  }

  /// Optimizes [bodies], of which none depends on another, and gives what
  /// [finished] makes of each.
  Future<List<MirFunction>> _optimizedIn(
    _Optimizers? optimizers,
    Iterable<MirFunction> bodies,
    MirFunction Function(MirFunction) finished,
  ) async {
    final own = <MirFunction>[], read = <MirFunction>[], all = <MirFunction>[];
    MirFunction reads(MirFunction body) {
      own.add(body);
      read.add(readConstantFields(body, _constantField));
      return read.last;
    }

    void take(MirFunction next) {
      final i = all.length;
      all.add(finished(_settled(own[i], read[i], next)));
    }

    final given = bodies.map(reads);
    if (optimizers == null) {
      _simplifiedHere(given.toList()).forEach(take);
    } else {
      await optimizers.each(given, take);
    }
    return all;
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

List<MirFunction> _simplifiedHere(List<MirFunction> bodies) {
  var packs = false;
  // Tests are small programs, and an isolate has to make the same of them.
  assert(packs = true);
  if (!packs) return bodies.map(_simplified).toList();
  final next = bodies.toList();
  for (var first = 0; first < next.length;) {
    final batch = _Batch.of(next, first);
    batch.open(batch.simplified, next);
    first = batch.end;
  }
  return next;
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
    ], eagerError: true);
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

  /// Optimizes [bodies], here if they are few, and gives each to [take] in
  /// order. The isolates start on the first ones while this still makes the
  /// others, and optimize the last ones while [take] has the first.
  Future<void> each(
    Iterable<MirFunction> bodies,
    void Function(MirFunction) take,
  ) async {
    final all = <MirFunction>[], sent = <_Batch>[];
    var waiting = 0;
    void send() {
      final batch = _Batch.of(all, sent.lastOrNull?.end ?? 0);
      _isolates[sent.length % _count].send(batch);
      sent.add(batch);
      waiting -= _sizeOf(all.getRange(batch.first, batch.end));
    }

    for (final body in bodies) {
      all.add(body);
      waiting += _sizeOf([body]);
      if (sent.isEmpty && waiting < 2 * _batchSize) continue;
      while (waiting >= _batchSize) {
        send();
      }
    }
    if (sent.isEmpty) return _simplifiedHere(all).forEach(take);
    if (sent.last.end < all.length) send();
    final replies = <int, _Batch>{};
    for (final batch in sent) {
      while (!replies.containsKey(batch.first)) {
        final reply = await _next() as _Batch;
        replies[reply.first] = reply;
      }
      batch.open(replies.remove(batch.first)!, all);
      all.getRange(batch.first, batch.end).forEach(take);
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
