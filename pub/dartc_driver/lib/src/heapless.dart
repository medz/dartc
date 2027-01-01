part of '../dartc_driver.dart';

/// The functions that a program needs to run without the heap: those that
/// `@heapless` marks, those that threads without an isolate enter, and what they
/// call. Throws a [CompileFailure] if the source marks one that uses the heap.
///
/// This looks at the [bodies] as the front end gives them, so the answer is the
/// same however they are optimized. What is added to a function later has to
/// leave those alone.
Set<Declaration> _heaplessFunctions(
  Map<Declaration, MirFunction> bodies,
  ProgramFacts facts,
) {
  final all = <Declaration>{}, problems = <SourceProblem>[];
  for (final MapEntry(key: root, value: fault) in facts.heapless.entries) {
    if (fault != null) {
      problems.add(_tell((path: [root], what: fault), facts));
    } else if (bodies.containsKey(root)) {
      final walk = _HeaplessWalk(root, .anywhere, bodies);
      if (walk.problem case final problem?) {
        problems.add(_tell(problem, facts));
      }
      all.addAll(walk.callers.keys);
    }
  }
  if (problems.isNotEmpty) throw CompileFailure(problems);
  for (final MapEntry(key: root, value: entry) in facts.entries.entries) {
    final use = entry.heapless;
    if (use == null || !bodies.containsKey(root)) continue;
    final walk = _HeaplessWalk(root, use, bodies);
    if (walk.problem case (:final path, :final what)?) {
      throw StateError('${path.map((id) => id.name).join(' calls ')} $what.');
    }
    all.addAll(walk.callers.keys);
  }
  return all;
}

/// The last function of the path does what the first one may not. Each calls the
/// next.
typedef _HeapUse = ({List<Declaration> path, String what});

SourceProblem _tell(_HeapUse problem, ProgramFacts facts) {
  final (:path, :what) = problem;
  final places = [for (final id in path) facts.places[id]];
  final first = places.first!, how = StringBuffer();
  for (final (i, place) in places.indexed.skip(1)) {
    how
      ..write(i == 1 ? ': it calls ' : ', which calls ')
      ..write(place == null ? path[i].name : "'${place.name}'");
    if (place case (name: _, :final at)?) how.write(' (${at.path}:${at.line})');
  }
  return SourceProblem(
    first.at.path,
    first.at.line,
    first.at.column,
    path.length == 1
        ? "'${first.name}' is heapless, but $what"
        : "'${first.name}' is heapless$how, but that $what",
  );
}

/// Whether the service [id] does without the heap. What takes a lock is not for a
/// function that interrupts another, which can have that.
bool _isHeapless(Declaration id, Heapless use) =>
    id == compareExchange ||
    id == enterKernel ||
    use != .inSignal &&
        (id == nativeAllocate ||
            id == nativeFree ||
            // This finds a function of C.
            id.library == 'dartc:asset');

/// What fails where a function of C is missing.
const _unresolved = Declaration(library: 'dartc:failures', name: 'unresolved');

/// Goes from [root] to all that it calls until one of these does what [use] does
/// not allow.
final class _HeaplessWalk(
  final Declaration root,
  final Heapless use,
  final Map<Declaration, MirFunction> _bodies,
) {
  /// The first caller of each function that was found.
  final callers = <Declaration, Declaration?>{};

  /// The way to the first function that uses the heap, and what that does.
  late final _HeapUse? problem = _look();

  _HeapUse? _look() {
    callers[root] = null;
    for (final pending = [root]; pending.isNotEmpty;) {
      final id = pending.removeLast(), body = _bodies[id]!;
      final failing = _failing(body.blocks, (b) => failureIn(b) != null);
      for (final block in body.blocks) {
        if (failing.contains(block.id)) {
          if (use == .anywhere || _isUnresolved(block)) continue;
          return (path: _wayTo(id), what: 'can throw');
        }
        if (block.end is Catch) {
          return (path: _wayTo(id), what: 'catches what is thrown');
        }
        for (final (_, op) in block.definitions) {
          if (_fault(op) case final what?) {
            return (path: _wayTo(id), what: what);
          }
          if (op case StaticCall(:final target)
              when _bodies.containsKey(target) &&
                  !callers.containsKey(target)) {
            callers[target] = id;
            pending.add(target);
          }
        }
      }
    }
    return null;
  }

  List<Declaration> _wayTo(Declaration last) {
    final way = [last];
    for (var id = callers[last]; id != null; id = callers[id]) {
      way.add(id);
    }
    return way.reversed.toList();
  }

  /// Whether a function of the system is missing there, without which nothing
  /// that asked for it works.
  static bool _isUnresolved(BasicBlock<MirOp> block) =>
      block.definitions.any((d) => d.$2.callees.contains(_unresolved));

  /// What [op] does that needs the heap, if anything.
  String? _fault(MirOp op) {
    if (op is StaticCall) {
      final StaticCall(:target) = op;
      return _bodies.containsKey(target) || _isHeapless(target, use)
          ? null
          : 'needs ${target.name} of the runtime';
    }
    final Effects(:reads, :writes, :allocates, :collects, :calls) = op.effects;
    return switch (op) {
      ReadShared() || WriteShared() => null,
      FunctionReference(target: currentIsolate) => 'asks for its isolate',
      ForeignCall(:final prototype) =>
        prototype.leaf ? null : 'calls a function of C that is no leaf',
      ReadBinding(:final word) || WriteBinding(:final word) =>
        "uses the variable '${word.getter.name.replaceFirst('get:', '')}'",
      _ when calls => 'calls what only a run tells',
      TextOp() when collects => 'makes a String',
      _ when collects || allocates.isNotEmpty => 'makes an object',
      _ when [...reads, ...writes].any(_ofObjects.contains) => 'uses an object',
      _ => null,
    };
  }

  static const _ofObjects = {
    MemoryKind.fields,
    MemoryKind.elements,
    MemoryKind.output,
  };
}

/// The blocks among [blocks] from which every way leads to one that [fails].
Set<BlockId> _failing<O extends Operation>(
  List<BasicBlock<O>> blocks,
  bool Function(BasicBlock<O>) fails,
) {
  final failing = <BlockId>{};
  for (var known = -1; known != failing.length;) {
    known = failing.length;
    for (final block in blocks.reversed) {
      final edges = block.end.edges;
      if (block.end is Stop ||
          fails(block) ||
          edges.isNotEmpty && edges.every((e) => failing.contains(e.block))) {
        failing.add(block.id);
      }
    }
  }
  return failing;
}

/// Whether [function], one of the [heapless], still does without the heap and
/// without its isolate where it does not fail. Tests ask that of the finished
/// code, since any phase can add to a function.
bool _staysHeapless(LirFunction function, Set<Declaration> heapless) {
  final failing = _failing(function.blocks, (_) => false);
  for (final block in function.blocks) {
    if (failing.contains(block.id)) continue;
    for (final (_, op) in block.definitions) {
      final uses = switch (op) {
        // One of these can collect where it fails.
        CallDirect(:final target) =>
          !heapless.contains(target) &&
              !_isHeapless(target, .anywhere) &&
              target != moveBytes &&
              target != fillBytes,
        CallOp(:final collects) => collects,
        DataAddress(:final symbol) =>
          symbol == heapState || symbol == _serviceSymbol(currentIsolate),
        _ => false,
      };
      if (uses) {
        final what = op is CallDirect ? op.target : op;
        throw StateError('${function.declaration} is not heapless: $what.');
      }
    }
  }
  return true;
}
