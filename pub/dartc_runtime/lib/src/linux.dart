part of '../dartc_runtime.dart';

const _tryLock = (library: 'libc', name: 'pthread_mutex_trylock');
const _exchange = (library: 'linux', name: 'exchange');
const _acquire = (library: 'linux', name: 'acquire');
const _futex = (library: 'linux', name: 'futex');
const _notify = (library: 'linux', name: 'notify');

/// Only these services can extend the worker dispatcher's call stack.
/// All their other calls are frameless leaves.
const linuxWorkerServices = {
  _mutexLock: _lockWord,
  _mutexUnlock: _unlockWord,
  _wait: _waitOnQueue,
  _notify: _notifyWaiters,
  _mapWorker: _reserveWorker,
  _unmapWorker: _releaseWorker,
  _startWorker: _launchWorker,
  _joinWorker: _awaitWorker,
};

/// Private implementations for callers inside a closed Linux image. The
/// containing C process owns any pthread objects it uses independently.
Map<Declaration, LirFunction Function()> linuxServices({
  required bool foreign,
  required bool workers,
  required bool resources,
}) => {
  ...linuxWorkerServices,
  // A foreign library can return a pointer for a process free or consume
  // one from a process malloc. Never cross allocator families.
  if (!foreign) ...{nativeAllocate: _reserveNative, nativeFree: _releaseNative},
  if (workers || resources || foreign)
    terminateCommand: () => _terminate(workers, resources, foreign),
};

const _exitGroup = (library: 'linux', name: 'exitGroup');
const _exit = (library: 'libc', name: 'exit');

/// The longest fatal exit path can include both resource finalization
/// and retiring a persistent pool. Only a private free can add a generated
/// frame through an indirect native finalizer call.
({LirFunction release, List<LirFunction> services}) linuxCommandFrames() => (
  release: _releaseNative(),
  services: [
    _reserveNative(),
    _terminate(true, true, false),
    _closePool(true, .linux),
    _trimPool(.linux),
    for (final build in linuxWorkerServices.values) build(),
  ],
);

/// A fatal command error and a failed print can both bypass threadMain's
/// return. The owner has joined the current batch before either effect.
/// A hosted process also owes its native libraries their exit handlers.
LirFunction _terminate(bool workers, bool resources, bool foreign) {
  final f = WordBuilder(terminateCommand), b = f.block(1);
  if (resources) b.call(closeResourcesAtExit, []);
  if (workers) b.call(_close, [b.add(DataAddress(threadPool))]);
  b.end = Return(b.call(foreign ? _exit : _exitGroup, b.parameters));
  return f.finish();
}

// The only direct process allocator pair admitted by the front end has
// private tokens. Keep the complete extent immediately before the aligned
// result. A zero request still has a unique releasable mapping.
const _header = 16;

LirFunction _reserveNative() {
  final f = WordBuilder(nativeAllocate), start = f.block(1);
  final map = f.block(), done = f.block(), fail = f.block();
  final bytes = start.offset(start.parameters.single, _header);
  final zero = start.number(0);
  start.end = Branch(
    start.add(SignedLessI64(bytes, start.number(_header))),
    fail.edge(),
    map.edge(),
  );
  final base = map.call(_map, [
    zero,
    bytes,
    map.number(3),
    map.number(0x22),
    map.number(-1),
    zero,
  ]);
  map.end = Branch(map.offset(base, 1), done.edge(), fail.edge());
  done.write(base, 0, bytes);
  done.end = Return(done.offset(base, _header));
  fail.end = Return(zero);
  return f.finish();
}

LirFunction _releaseNative() {
  final f = WordBuilder(nativeFree), start = f.block(1);
  final release = f.block(), done = f.block();
  final address = start.parameters.single;
  start.end = Branch(address, release.edge(), done.edge());
  final base = release.offset(address, -_header);
  release.call(_unmap, [base, release.read(base, 0)]);
  release.end = Jump(done.edge());
  done.end = Return(done.number(0));
  return f.finish();
}

const linuxServiceCalls = {
  _exit: 1,
  _exitGroup: 1,
  _close: 1,
  closeResourcesAtExit: 0,
  ..._synchronization,
  _notify: 2,
  _tryLock: 1,
  _exchange: 2,
  _acquire: 1,
  _futex: 4,
  ..._stackCalls,
  _map: 6,
  _unmap: 2,
  _protect: 3,
  _signalMask: 4,
  _clone: 3,
};

const _waitPrivate = 128, _wakePrivate = 129;

/// A wait may end before sleeping (the expected value has changed), after a
/// signal, or spuriously. In all three cases the caller retests its predicate.
void _sleepOn(
  WordBuilder f,
  WordBlock b,
  ValueId address,
  ValueId expected,
  Edge retry, {
  bool shared = false,
}) {
  final zero = b.number(0);
  final result = b.call(_futex, [
    address,
    b.number(shared ? 0 : _waitPrivate),
    expected,
    zero,
  ]);
  final interrupted = b.add(EqualI64(result, b.number(-4)));
  final changed = b.add(EqualI64(result, b.number(-11)));
  final ok = b.add(OrI64(interrupted, changed));
  final failed = f.block()..cold = true;
  b.end = Branch(b.add(SelectI64(ok, zero, result)), failed.edge(), retry);
  failed.end = Return(failed.call(_abortProcess, []));
}

void _wakeOne(WordBuilder f, WordBlock b, ValueId address, Edge next) {
  final zero = b.number(0);
  final result = b.call(_futex, [
    address,
    b.number(_wakePrivate),
    b.number(1),
    zero,
  ]);
  final failed = f.block()..cold = true;
  b.end = Branch(b.add(SignedLessI64(result, zero)), failed.edge(), next);
  failed.end = Return(failed.call(_abortProcess, []));
}

/// Zero is unlocked, one is held, and two obliges the next release to wake a
/// contender. A failed try never overwrites a pending wake. The slow path
/// acquires as two so the remaining waiters continue to make progress.
LirFunction _lockWord() {
  final f = WordBuilder(_mutexLock), start = f.block(1);
  final slow = f.block(), wait = f.block(), done = f.block();
  final lock = start.parameters.single;
  start.end = Branch(start.call(_tryLock, [lock]), slow.edge(), done.edge());
  final two = slow.number(2);
  slow.end = Branch(
    slow.call(_exchange, [lock, two]),
    wait.edge(),
    done.edge(),
  );
  _sleepOn(f, wait, lock, two, slow.edge());
  done.end = Return(done.number(0));
  return f.finish();
}

LirFunction _unlockWord() {
  final f = WordBuilder(_mutexUnlock), start = f.block(1);
  final wake = f.block(), done = f.block();
  final lock = start.parameters.single, zero = start.number(0);
  final previous = start.call(_exchange, [lock, zero]);
  start.end = Branch(start.offset(previous, -2), done.edge(), wake.edge());
  _wakeOne(f, wake, lock, done.edge());
  done.end = Return(zero);
  return f.finish();
}

/// The pool mutex protects a chain of sleeping frames. Each waiter has its
/// own single-use futex. A notification cannot wrap around while a worker
/// is descheduled, even if the owner completes arbitrarily many batches.
LirFunction _waitOnQueue() {
  final f = WordBuilder(_wait), start = f.block(2);
  final sleep = f.block(), reacquire = f.block(), done = f.block();
  final [queue, lock] = start.parameters;
  final node = start.add(StackSpace(16)), zero = start.number(0);
  start.write(node, 0, zero);
  start.write(node, 8, start.read(queue, 0));
  start.write(queue, 0, node);
  start.end = Jump(sleep.edge());
  sleep.unlock(lock);
  _sleepOn(f, sleep, node, zero, reacquire.edge());
  reacquire.lock(lock);
  reacquire.end = Branch(reacquire.read(node, 0), done.edge(), sleep.edge());
  done.end = Return(zero);
  return f.finish();
}

/// The owner publishes the number of helpers it can admit. During trimming
/// every worker is eligible for a wake, including the ones about to exit.
/// No new frame can enter this list until the caller releases the mutex.
LirFunction _notifyWaiters() {
  final f = WordBuilder(_notify), start = f.block(2);
  final check = f.block(1),
      take = f.block(),
      wake = f.block(),
      done = f.block();
  final [queue, limit] = start.parameters;
  start.end = Jump(check.edge([limit]));
  final left = check.parameters.single;
  check.end = Branch(left, take.edge(), done.edge());
  final node = take.read(queue, 0);
  take.end = Branch(node, wake.edge(), done.edge());
  wake.write(queue, 0, wake.read(node, 8));
  wake.call(_exchange, [node, wake.number(1)]);
  _wakeOne(f, wake, node, check.edge([wake.offset(left, -1)]));
  done.end = Return(done.number(0));
  return f.finish();
}
