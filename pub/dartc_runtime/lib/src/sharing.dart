part of '../dartc_runtime.dart';

const _shareTrace = Declaration(library: 'dartc:runtime', name: 'shareTrace');
const _traceShare = Declaration(library: 'dartc:runtime', name: 'traceShare');
const _lockTrace = Declaration(library: 'dartc:runtime', name: 'lockTrace');
const _traceClaim = Declaration(library: 'dartc:runtime', name: 'claimTrace');

/// Tells whether a collection has the threads. Only isolates ask.
const traceOwner = 'dartc.trace';

/// How a collection gets threads that trace with it.
final class const MarkingThreads(
  final Host host,

  /// The symbol of what each of them runs.
  final String Function(Declaration) symbol, {

  /// How many threads trace at most, with the one that collects.
  final int? most,

  /// Whether another isolate can collect at the same time.
  required final bool hasRivals,
});

/// More threads than this find too little to do.
const _mostTracers = 4;

/// What a collection marks alone. Starting threads takes about as long.
const _aloneBytes = 1 << 17;

/// How many of these bytes each root stands for before it is read.
const _rootBytes = 64;

/// A smaller heap is not worth the threads. The bytes of the live objects in a
/// larger one than half of all could need more places on the work stack than
/// there are, as objects wait there once for each reference to them. On Windows
/// it is a quarter, so that those places stay apart from the other tables.
const _sharedHeapBytes = 1 << 23;

/// What the threads of one trace share, on the stack of the first of them. The
/// lock guards all, and the work stack of the heap, from which the threads take
/// what others left there.
const _self = 0, _traceLock = 8, _tracing = 16, _traced = 24, _tracers = 32;

/// The places of a thread's own work stack, and how many it takes at a time.
const _ownPlaces = 256, _takenPlaces = 128;

/// Half of the stack that the system gives a thread has room for these.
int _mostPlaces(Host host) => host == .windows ? 1 << 14 : 1 << 15;

/// How often a thread without work looks for some before it ends.
const _looks = 1 << 15;

/// How many objects wait for the cache to fetch them.
const _ahead = 16;

/// The elements of a longer array than this many bytes are cut in halves.
const _longArray = 4096;

/// The places that the work stack of a thread needs.
///
/// It is halved before each object, which then adds all that it refers to. So
/// wide objects one after another take it to twice what one of them has. An
/// array adds two places each time that it is cut in halves.
int _tracerPlaces(HeapPlan plan) {
  final most = plan.layouts.fold(0, (n, l) => max(n, l.references.length));
  return _ownPlaces + 2 * most + 48;
}

List<LirFunction> _sharedTracing(
  HeapPlan plan,
  _Features features,
  MarkingThreads threads,
) {
  final places = _tracerPlaces(plan);
  return [
    _Sharing(threads, (places * 8 + (3 << 12) - 1) & -(1 << 12)).build(),
    if (threads.hasRivals) _claimStack(_traceClaim, places * 8 + (1 << 12)),
    _lockOfTrace(),
    _SharedTracer(features, places).build(),
  ];
}

/// Traces what is on the work stack up to the parameter, if threads can help.
/// It gives zero, and changes nothing, if they cannot.
/// Each of them needs [_stackBytes].
final class _Sharing(final MarkingThreads threads, final int _stackBytes) {
  final f = WordBuilder(_shareTrace);
  late final bool _kernel = threads.host == .linux;
  late final bool _commits = threads.host == .windows;

  LirFunction build() {
    final start = f.block(1), count = f.block(), alone = f.block();
    final top = start.parameters.single, zero = start.number(0);
    alone.end = Return(zero);
    final heap = start.add(DataAddress(heapState));
    final base = start.read(heap, _start);
    final size = start.distance(base, start.read(heap, _end));
    // Ask once in a collection.
    start.write(heap, _alone, start.number(-1 >>> 1));
    start.end = Branch(
      start.add(
        UnsignedLessI64(
          start.offset(size, -_sharedHeapBytes),
          start.number(_reserve ~/ (_commits ? 4 : 2) - _sharedHeapBytes),
        ),
      ),
      count.edge(),
      alone.edge(),
    );
    final counted = _processors(count, alone);
    final width = minimum(
      counted,
      counted.parameters.single,
      counted.number(min(threads.most ?? _mostTracers, _mostTracers)),
    );
    // One thread gains too: only this trace fetches objects before it reads them.
    var claimed = counted;
    final owner = threads.hasRivals
        ? claimed.add(DataAddress(traceOwner))
        : null;
    if (owner != null) {
      // An exhausted stack is found here, where nothing is shared yet.
      claimed.call(_traceClaim, []);
      final next = f.block();
      claimed.end = Branch(
        claimed.call(compareExchange, [owner, zero, claimed.number(1)]),
        alone.edge(),
        next.edge(),
      );
      claimed = next;
    }
    (ValueId, ValueId)? added;
    if (_commits) {
      // The stack has memory for each object, but not for each reference.
      final half = claimed.shiftedRight(size, 1);
      final more = claimed.offset(claimed.sum(base, half), _work);
      added = (more, half);
      final refused = f.block()..cold = true, given = f.block();
      claimed.end = Branch(
        claimed.call(protectPages, [more, half, claimed.number(3)]),
        refused.edge(),
        given.edge(),
      );
      if (owner != null) refused.add(ReleaseWord(owner, zero));
      refused.end = Jump(alone.edge());
      claimed = given;
    }
    final launch = _uncolored(claimed, claimed.offset(base, _work), top);
    launch.write(heap, _workTop, top);
    final control = launch.add(StackSpace(_tracers + (_mostTracers - 1) * 8));
    launch.write(control, _self, control);
    launch.write(control, _traceLock, zero);
    launch.write(control, _tracing, zero);
    launch.write(control, _traced, heap);
    final done = _run(launch, control, width);
    if (added case (final more, final bytes)) {
      done.call(retirePages, [more, bytes]);
    }
    if (owner != null) done.add(ReleaseWord(owner, zero));
    done.end = Return(done.number(1));
    return f.finish();
  }

  /// How many processors this process may use, if that can be told.
  WordBlock _processors(WordBlock b, WordBlock unknown) {
    if (_kernel) return _permittedCpus(f, b, unknown);
    final counted = f.block(1);
    b.end = Jump(
      counted.edge([
        b.call(systemSetting, [b.number(58)]),
      ]),
    );
    return counted;
  }

  /// Objects on the stack have their color, but only a mark tells that a thread
  /// has an object. Each would pass over them if they kept it.
  WordBlock _uncolored(WordBlock b, ValueId bottom, ValueId top) {
    final each = f.block(1), read = f.block(), clear = f.block();
    final done = f.block();
    b.end = Jump(each.edge([top]));
    final p = each.parameters.single;
    each.end = Branch(
      each.add(SignedLessI64(bottom, p)),
      read.edge(),
      done.edge(),
    );
    final last = read.read(p, -8);
    read.end = Branch(
      read.add(AndI64(last, read.number(1))),
      each.edge([read.offset(p, -16)]),
      clear.edge(),
    );
    // One that waits only because the program wrote to it is not armed.
    final color = clear.add(
      SelectI64(
        clear.add(LoadWord(last, .byte, _armed)),
        clear.number(0),
        clear.add(LoadWord(last, .byte, _color)),
      ),
    );
    clear.add(StoreWord(last, color, .byte, _color));
    clear.end = Jump(each.edge([clear.offset(p, -8)]));
    return done;
  }

  /// Traces with [width] threads, or with as many as can start.
  WordBlock _run(WordBlock b, ValueId control, ValueId width) {
    final entry = threads.symbol(_traceShare), zero = b.number(0);
    final step = f.block(1), make = f.block(), trace = f.block(1);
    final others = f.block(1), wait = f.block(), done = f.block();
    ValueId? stacks;
    // The depth is known, so one mapping without guards has all the stacks. The
    // kernel refuses an empty one, and then this thread traces alone.
    final bytes = b.scaled(b.offset(width, -1), _stackBytes);
    if (_kernel) {
      stacks = b.call(mapPages, [
        zero,
        bytes,
        b.number(3), // PROT_READ | PROT_WRITE
        b.number(0x8022), // MAP_PRIVATE | MAP_ANONYMOUS | MAP_POPULATE
        b.number(-1),
        zero,
      ]);
    }
    b.end = stacks == null
        ? Jump(step.edge([zero]))
        : Branch(
            b.add(SignedLessI64(stacks, zero)),
            trace.edge([zero]),
            step.edge([zero]),
          );

    /// Where the thread [i] has its record or its handle.
    ValueId place(WordBlock b, ValueId i) => stacks == null
        ? b.advance(b.offset(control, _tracers), i, 8)
        : b.offset(
            b.advance(stacks, i, _stackBytes),
            _stackBytes - workerNodeBytes,
          );

    final i = step.parameters.single, next = make.offset(i, 1);
    step.end = Branch(
      step.add(SignedLessI64(step.offset(i, 1), width)),
      make.edge(),
      trace.edge([i]),
    );
    final thread = place(make, i), action = make.add(DataAddress(entry));
    if (_kernel) make.write(thread, _self, control);
    make.end = Branch(
      make.status(
        _kernel ? startWorker : createThread,
        _kernel ? [action, thread] : [thread, zero, action, control],
      ),
      trace.edge([i]),
      step.edge([next]),
    );

    trace.call(_traceShare, [control]);
    trace.end = Jump(others.edge([trace.parameters.single]));
    final left = others.parameters.single, last = wait.offset(left, -1);
    others.end = Branch(left, wait.edge(), done.edge());
    final other = place(wait, last);
    if (_kernel) {
      wait.call(joinWorker, [other]);
    } else {
      wait.call(joinThread, [wait.read(other, 0), zero]);
    }
    wait.end = Jump(others.edge([last]));
    // The kernel refuses what is no mapping, and nothing else happens then.
    if (stacks != null) {
      done.call(unmapPages, [stacks, bytes]);
    }
    return done;
  }
}

/// No thread holds this lock for longer than it takes to move a few places.
LirFunction _lockOfTrace() {
  final f = WordBuilder(_lockTrace), start = f.block(1);
  final take = f.block(), look = f.block(), done = f.block();
  final lock = start.offset(start.parameters.single, _traceLock);
  start.end = Jump(take.edge());
  take.end = Branch(
    take.call(compareExchange, [lock, take.number(0), take.number(1)]),
    look.edge(),
    done.edge(),
  );
  look.end = Branch(look.add(AcquireWord(lock)), look.edge(), take.edge());
  done.end = Return(done.number(0));
  return f.finish();
}
