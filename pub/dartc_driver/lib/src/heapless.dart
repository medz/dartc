part of '../dartc_driver.dart';

/// The functions that a program needs to run without the heap: those that
/// `@heapless` marks, those that threads without an isolate enter, and what they
/// call. Throws a [CompileFailure] if the source marks one that uses the heap.
///
/// A program whose `main` is heapless has no runtime. What fails in it ends the
/// process, as in a thread without an isolate.
///
/// This looks at the [bodies] as the front end gives them, so the answer is the
/// same however they are optimized. What is added to a function later has to
/// leave those alone. Those `ofThreads` do without the heap even where they fail.
({Set<Declaration> all, Set<Declaration> ofThreads}) _heaplessFunctions(
  Map<Declaration, MirFunction> bodies,
  ProgramFacts facts,
) {
  final all = <Declaration>{}, problems = <SourceProblem>[];
  final threads = <Declaration>[];
  for (final MapEntry(key: root, value: fault) in facts.heapless.entries) {
    if (fault != null) {
      problems.add(_tell((path: [root], what: fault), facts));
    } else if (bodies.containsKey(root)) {
      final walk = _HeaplessWalk(root, .anywhere, bodies);
      if (walk.problem case final problem?) {
        // A function of the source that has no body looks like the runtime.
        for (final id in bodies[problem.path.last]!.callees) {
          if (!facts.places.containsKey(id)) continue;
          if (facts.refusals[id] case final refusal?) throw refusal;
        }
        problems.add(_tell(problem, facts));
      }
      all.addAll(walk.callers.keys);
      // Nothing of such a program throws.
      if (root == facts.start) threads.add(root);
    }
  }
  for (final MapEntry(key: root, value: entry) in facts.entries.entries) {
    final use = entry.heapless;
    if (use == null || !bodies.containsKey(root)) continue;
    final walk = _HeaplessWalk(root, use, bodies);
    if (walk.problem case (:final path, :final what)?) {
      if (use != .onThread) {
        throw StateError('${path.map((id) => id.name).join(' calls ')} $what.');
      }
      // The program knows nothing of the entry before its function.
      final own = (path: path.sublist(1), what: what);
      problems.add(_tell(own, facts, 'runs in a thread'));
    }
    use == .onThread ? threads.add(root) : all.addAll(walk.callers.keys);
  }
  if (problems.isNotEmpty) throw CompileFailure(problems);
  final ofThreads = {
    if (threads.isNotEmpty)
      ..._ThreadFunctions(bodies, facts, all).make(threads),
  };
  return (all: all..addAll(ofThreads), ofThreads: ofThreads);
}

/// The last function of the path does what the first one may not. Each calls the
/// next.
typedef _HeapUse = ({List<Declaration> path, String what});

SourceProblem _tell(
  _HeapUse problem,
  ProgramFacts facts, [
  String use = 'is heapless',
]) {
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
        ? "'${first.name}' $use, but $what"
        : "'${first.name}' $use$how, but that $what",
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
            threadFunctions.containsKey(id) ||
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
          if (use == .anywhere || use == .onThread || _isUnresolved(block)) {
            continue;
          }
          return (path: _wayTo(id), what: 'can throw');
        }
        if (block.end is Catch) {
          return (path: _wayTo(id), what: 'catches what is thrown');
        }
        for (final (value, op) in block.definitions) {
          if (_heapFault(op, use, _bodies) case final what?) {
            // This surprises where `=>` gives a number in a void function.
            final isResult = switch (block.end) {
              Return(value: final given) => given == value,
              _ => false,
            };
            return (
              path: _wayTo(id),
              what: isResult && what == _makesObject
                  ? '$what of its result'
                  : what,
            );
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
}

const _makesObject = 'makes an object';

/// What [op] does that a function for [use] may not, if anything.
String? _heapFault(
  MirOp op,
  Heapless use,
  Map<Declaration, MirFunction> bodies,
) {
  if (op is StaticCall) {
    final StaticCall(:target) = op;
    return bodies.containsKey(target) || _isHeapless(target, use)
        ? null
        : target == consoleLine
        ? 'prints'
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
    _ when collects || allocates.isNotEmpty => _makesObject,
    // Only constants can be there to read.
    _
        when reads.contains(MemoryKind.output) ||
            writes.any(_ofObjects.contains) =>
      'uses an object',
    _ => null,
  };
}

const _ofObjects = {MemoryKind.fields, MemoryKind.elements, MemoryKind.output};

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
/// without its isolate. Only one that is not [ofThreads] may need these where it
/// fails. Tests ask that of the finished code, since any phase can add to a
/// function.
bool _staysHeapless(
  LirFunction function,
  Set<Declaration> heapless,
  Set<Declaration> ofThreads,
) {
  final failing = ofThreads.contains(function.declaration)
      ? const <BlockId>{}
      : _failing(
          function.blocks,
          (b) => b.definitions.any(
            (d) => switch (d.$2) {
              CallDirect(:final target) => endings.contains(target),
              _ => false,
            },
          ),
        );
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
