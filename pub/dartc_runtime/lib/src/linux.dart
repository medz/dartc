part of '../dartc_runtime.dart';

const systemThreadId = (library: 'system', name: 'gettid');
const _processId = (library: 'linux', name: 'getpid');
const _sendSignal = (library: 'linux', name: 'tgkill');
const _signalAction = (library: 'libc', name: 'rt_sigaction');
const _tryLock = (library: 'libc', name: 'pthread_mutex_trylock');
const _exchange = (library: 'linux', name: 'exchange');
const _exchangeWord = (library: 'linux', name: 'exchangeWord');
const _futex = (library: 'linux', name: 'futex');
const _notify = (library: 'linux', name: 'notify');

/// Only these services can extend the worker dispatcher's call stack.
/// All their other calls are frameless leaves.
const _linuxWorkerServices = {
  abortProcess: _abortLinux,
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
/// [clock] names the function of the kernel's library that reads clocks, for
/// a program that keeps its initial stack to find it.
Map<Declaration, LirFunction Function()> linuxServices({
  required String Function(Declaration) symbol,
  required String? clock,
  required bool foreign,
  required bool workers,
  required bool resources,
}) => {
  ..._linuxWorkerServices,
  if (clock != null) ...{
    _clock: _readLinuxClock,
    _findClock: () => _searchLinuxClock(symbol, clock),
  },
  systemRecursiveLock: () => _enterRecursive(tryOnly: false),
  systemRecursiveTry: () => _enterRecursive(tryOnly: true),
  systemRecursiveUnlock: _leaveRecursive,
  // A foreign library can return a pointer for a process free or consume
  // one from a process malloc. Never cross allocator families.
  if (!foreign) ...{nativeAllocate: _reserveNative, nativeFree: _releaseNative},
  if (workers || resources || foreign)
    terminateCommand: () =>
        _terminate(foreign ? _exit : _exitGroup, workers, resources),
};

const _exitGroup = (library: 'linux', name: 'exitGroup');
const _exit = (library: 'libc', name: 'exit');

/// A fatal command error and a failed print can both bypass threadMain's
/// return. The owner has joined the current batch before either effect.
/// A hosted process also owes its native libraries their exit handlers.
LirFunction _terminate(Declaration exit, bool workers, bool resources) {
  final f = WordBuilder(terminateCommand), b = f.block(1);
  if (resources) b.call(closeResourcesAtExit, []);
  if (workers) b.call(_close, [b.add(DataAddress(threadPool))]);
  b.end = Return(b.call(exit, b.parameters));
  return f.finish();
}

const _header = 16;

ValueId _mapPrivate(WordBlock block, ValueId bytes) {
  final zero = block.number(0);
  return block.call(_map, [
    zero,
    bytes,
    block.number(3),
    block.number(0x22),
    block.number(-1),
    zero,
  ]);
}

const _freed = 'linux.freed', _maxKept = 1 << 25;

/// Every block is a mapping with its extent right before the result, so that
/// even a request for nothing can be freed. Up to [_maxKept] the extent is a
/// power of two, and the block freed last serves the next request of its size.
/// Taking it by an exchange lets any two threads allocate and free at once.
LirFunction _reserveNative() {
  final f = WordBuilder(nativeAllocate), check = f.block(1);
  final size = check.parameters.single;
  final small = f.block(), map = f.block(1), done = f.block(2);
  final kept = f.block(), valid = f.block(), fail = f.block();
  final bytes = check.offset(size, _header);
  check.end = Branch(
    check.add(SignedLessI64(bytes, check.number(_header))),
    fail.edge(),
    valid.edge(),
  );
  valid.end = Branch(
    valid.add(UnsignedLessI64(valid.number(_maxKept), bytes)),
    map.edge([bytes]),
    small.edge(),
  );
  final page = small.number(4095);
  final last = small.add(OrI64(small.offset(bytes, -1), page));
  final power = small.add(
    SubI64(small.number(64), small.add(CountZerosI64(last))),
  );
  final extent = small.add(ShiftLeftI64(small.number(1), power));
  final block = small.call(_exchangeWord, [
    _slotOf(small, power),
    small.number(0),
  ]);
  small.end = Branch(block, kept.edge(), map.edge([extent]));
  kept.end = Return(kept.offset(block, _header));
  final base = _mapPrivate(map, map.parameters.single);
  map.end = Branch(
    map.offset(base, 1),
    done.edge([base, map.parameters.single]),
    fail.edge(),
  );
  final [address, length] = done.parameters;
  done.write(address, 0, length);
  done.end = Return(done.offset(address, _header));
  fail.end = Return(fail.number(0));
  return f.finish();
}

LirFunction _releaseNative() {
  final f = WordBuilder(nativeFree), start = f.block(1);
  final live = f.block(), keep = f.block(), done = f.block();
  final unmap = f.block(1);
  final address = start.parameters.single;
  start.end = Branch(address, live.edge(), done.edge());
  final base = live.offset(address, -_header);
  final extent = live.read(base, 0);
  live.end = Branch(
    live.add(UnsignedLessI64(live.number(_maxKept), extent)),
    unmap.edge([base]),
    keep.edge(),
  );
  final power = keep.add(CountZerosI64(extent, trailing: true));
  final previous = keep.call(_exchangeWord, [_slotOf(keep, power), base]);
  keep.end = Branch(previous, unmap.edge([previous]), done.edge());
  // The C release function returns void.
  unmap.end = Return(unmap.call(_unmap, [unmap.parameters.single, extent]));
  done.end = Return(done.number(0));
  return f.finish();
}

ValueId _slotOf(WordBlock block, ValueId power) => block.add(
  AddI64(
    block.add(DataAddress(_freed)),
    block.add(MulI64(power, block.number(8))),
  ),
);

const linuxServiceCalls = {
  _processId: 0,
  _sendSignal: 3,
  _signalAction: 4,
  systemThreadId: 0,
  _exit: 1,
  _exitGroup: 1,
  _close: 1,
  closeResourcesAtExit: 0,
  ..._synchronization,
  _notify: 2,
  _tryLock: 1,
  _exchange: 2,
  _exchangeWord: 2,
  _futex: 4,
  ..._stackCalls,
  _map: 6,
  _unmap: 2,
  protectPages: 3,
  _signalMask: 4,
  _clone: 3,
  _findClock: 0,
};

/// Keep the caller's SIGABRT handler, including one that exits the process.
/// It must run on the failing thread even if the thread inherited a blocked
/// signal. If it returns, or the disposition was ignore, restore the default
/// and signal this thread once more. Never resume a failed native entry.
LirFunction _abortLinux() {
  const sigabrt = 6, unblock = 1;
  final f = WordBuilder(abortProcess), b = f.block();
  final zero = b.number(0), bytes = b.number(8), signal = b.number(sigabrt);
  final buffer = b.add(StackSpace(32));
  b.write(buffer, 0, b.number(1 << (sigabrt - 1)));
  b.call(_signalMask, [b.number(unblock), buffer, zero, bytes]);
  final pid = b.call(_processId, []), tid = b.call(systemThreadId, []);
  b.call(_sendSignal, [pid, tid, signal]);
  // SIG_DFL, flags, restorer and kernel signal mask are all zero.
  for (final offset in [0, 8, 16, 24]) {
    b.write(buffer, offset, zero);
  }
  b.call(_signalAction, [signal, buffer, zero, bytes]);
  b.call(_sendSignal, [pid, tid, signal]);
  b.end = Return(b.call(_exitGroup, [b.number(128 + sigabrt)]));
  return f.finish();
}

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
  failed.end = Return(failed.call(abortProcess, []));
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
  failed.end = Return(failed.call(abortProcess, []));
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

// A C entry may synchronously return through another export of this
// image before its first call has finished. The low word remains the
// ordinary waitable mutex. Only its live owner can observe a matching
// kernel TID. It alone touches the depth of the nested calls.
const systemRecursiveLock = (library: 'system', name: 'recursiveLock');
const systemRecursiveTry = (library: 'system', name: 'recursiveTry');
const systemRecursiveUnlock = (library: 'system', name: 'recursiveUnlock');
const _holder = 8, _nesting = 16;
const systemRecursiveBytes = _nesting + 8;

LirFunction _enterRecursive({required bool tryOnly}) {
  final f = WordBuilder(tryOnly ? systemRecursiveTry : systemRecursiveLock);
  final start = f.block(1), check = f.block(), fail = f.block()..cold = true;
  final lock = start.parameters.single;
  final tid = start.call(systemThreadId, []);
  // A denied syscall cannot identify an owner.
  start.end = Branch(
    start.add(SignedLessI64(tid, start.number(1))),
    fail.edge(),
    check.edge(),
  );
  fail.end = Return(fail.call(abortProcess, []));
  final nested = f.block(), take = f.block(), acquired = f.block();
  final owner = check.offset(lock, _holder);
  final current = check.add(AcquireWord(owner));
  check.end = Branch(
    check.add(EqualI64(tid, current)),
    nested.edge(),
    take.edge(),
  );
  nested.write(lock, _nesting, nested.offset(nested.read(lock, _nesting), 1));
  nested.end = Return(nested.number(0));
  if (tryOnly) {
    final busy = f.block();
    take.end = Branch(
      take.call(_tryLock, [lock]),
      busy.edge(),
      acquired.edge(),
    );
    busy.end = Return(busy.number(1));
  } else {
    take
      ..lock(lock)
      ..end = Jump(acquired.edge());
  }
  acquired
    ..add(ReleaseWord(owner, tid))
    ..end = Return(acquired.number(0));
  return f.finish();
}

LirFunction _leaveRecursive() {
  final f = WordBuilder(systemRecursiveUnlock);
  final start = f.block(1), nested = f.block(), release = f.block();
  final lock = start.parameters.single;
  final depth = start.read(lock, _nesting);
  start.end = Branch(depth, nested.edge(), release.edge());
  nested
    ..write(lock, _nesting, nested.offset(depth, -1))
    ..end = Return(nested.number(0));
  // Clear identity before another thread can acquire the mutex.
  release
    ..add(ReleaseWord(release.offset(lock, _holder), release.number(0)))
    ..end = Return(release.call(_mutexUnlock, [lock]));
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
