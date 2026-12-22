part of '../dartc_runtime.dart';

const linuxThreadId = (library: 'linux', name: 'gettid');
const _processId = (library: 'linux', name: 'getpid');
const _sendSignal = (library: 'linux', name: 'tgkill');
const _signalAction = (library: 'libc', name: 'rt_sigaction');
const _tryLock = (library: 'libc', name: 'pthread_mutex_trylock');
const _exchange = (library: 'linux', name: 'exchange');
const _futex = (library: 'linux', name: 'futex');
const _notify = (library: 'linux', name: 'notify');

/// Only these services can extend the worker dispatcher's call stack.
/// All their other calls are frameless leaves.
const linuxWorkerServices = {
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
Map<Declaration, LirFunction Function()> linuxServices({
  required bool foreign,
  required bool workers,
  required bool resources,
  bool slots = false,
}) => {
  ...linuxWorkerServices,
  linuxRecursiveLock: () => _enterRecursive(tryOnly: false),
  linuxRecursiveTry: () => _enterRecursive(tryOnly: true),
  linuxRecursiveUnlock: _leaveRecursive,
  linuxContend: _contend,
  linuxWakeContender: _wakeContender,
  // A foreign library can return a pointer for a process free or consume
  // one from a process malloc. Never cross allocator families.
  if (!foreign) ...{
    if (slots) _mapAllocation: () => _reserveNative(_mapAllocation),
    nativeAllocate: slots ? _takeSlot : () => _reserveNative(nativeAllocate),
    nativeFree: () => _releaseNative(slots),
  },
  if (workers || resources || foreign)
    terminateCommand: () => _terminate(workers, resources, foreign),
};

const _exitGroup = (library: 'linux', name: 'exitGroup');
const _exit = (library: 'libc', name: 'exit');

/// The longest fatal exit path can include both resource finalization
/// and retiring a persistent pool. Only a private free can add a generated
/// frame through an indirect native finalizer call.
({LirFunction release, List<LirFunction> services}) linuxCommandFrames() => (
  release: _releaseNative(true),
  services: [
    _takeSlot(),
    _reserveNative(_mapAllocation),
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

// A word tracks one minimum Linux page of small allocations. A set bit
// denotes a live slot. Only the owner allocates, releases and runs native
// finalizers here. The parallel scalar workers never use these addresses.
const linuxNativeSlots = 'linux.nativeSlots';
const _slotShift = 6, _slotBytes = 1 << _slotShift;
const _slotCount = 64;
const _header = 16;
const linuxNativeBytes = _header + _slotCount * _slotBytes;

// Storage is word-aligned. Leave the first word for the bitmap, rounding
// the payload up to the alignment required by both malloc ABIs.
ValueId _firstSlot(WordBlock b, ValueId slots) =>
    b.add(AndI64(b.offset(slots, _header), b.number(-_header)));

const _mapAllocation = (library: 'linux', name: 'mapAllocation');

/// Tail-transfer the original request when it needs a mapping. Only that
/// path needs a frame to preserve the extent across the call to mmap.
LirFunction _takeSlot() {
  final f = WordBuilder(nativeAllocate), start = f.block(1);
  final size = start.parameters.single;
  final search = f.block(), take = f.block(), map = f.block()..cold = true;
  start.end = Branch(
    start.add(UnsignedLessI64(size, start.number(_slotBytes + 1))),
    search.edge(),
    map.edge(),
  );
  final slots = search.add(DataAddress(linuxNativeSlots));
  final used = search.read(slots, 0);
  final free = search.add(XorI64(used, search.number(-1)));
  search.end = Branch(free, take.edge(), map.edge());
  // OR with the successor sets just the first clear bit, including bit 63.
  take.write(slots, 0, take.add(OrI64(used, take.offset(used, 1))));
  final index = take.add(CountZerosI64(free, trailing: true));
  take.end = Return(take.advance(_firstSlot(take, slots), index, _slotBytes));
  map.end = Return(map.call(_mapAllocation, [size]));
  return f.finish();
}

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

// Larger or simultaneous excess requests own a mapping. Keep the complete
// extent immediately before the result. Even a zero request is releasable.
LirFunction _reserveNative(Declaration entry) {
  final f = WordBuilder(entry), check = f.block(1);
  final size = check.parameters.single;
  final map = f.block(), done = f.block(), fail = f.block();
  final bytes = check.offset(size, _header);
  final zero = check.number(0);
  check.end = Branch(
    check.add(SignedLessI64(bytes, check.number(_header))),
    fail.edge(),
    map.edge(),
  );
  final base = _mapPrivate(map, bytes);
  map.end = Branch(map.offset(base, 1), done.edge(), fail.edge());
  done.write(base, 0, bytes);
  done.end = Return(done.offset(base, _header));
  fail.end = Return(zero);
  return f.finish();
}

LirFunction _releaseNative(bool slots) {
  final f = WordBuilder(nativeFree), start = f.block(1);
  final live = f.block(), done = f.block();
  final address = start.parameters.single;
  start.end = Branch(address, live.edge(), done.edge());
  final release = slots ? f.block() : live;
  if (slots) {
    done.cold = release.cold = true;
    final drop = f.block();
    final base = live.add(DataAddress(linuxNativeSlots));
    // A slot starts 8 or 16 bytes after the word, plus i whole strides.
    // Dropping the low bits removes that gap too. A mapped allocation
    // cannot start in this reservation, and a lower address wraps high.
    final offset = live.distance(base, address);
    final index = live.add(ShiftRightI64(offset, _slotShift));
    live.end = Branch(
      live.add(UnsignedLessI64(index, live.number(_slotCount))),
      drop.edge(),
      release.edge(),
    );
    final bit = drop.add(ShiftLeftI64(drop.number(1), index));
    drop.write(base, 0, drop.add(XorI64(drop.read(base, 0), bit)));
    drop.end = Return(drop.number(0));
  }
  final base = release.offset(address, -_header);
  // The C release function returns void.
  release.end = Return(release.call(_unmap, [base, release.read(base, 0)]));
  done.end = Return(done.number(0));
  return f.finish();
}

const linuxServiceCalls = {
  _processId: 0,
  _sendSignal: 3,
  _signalAction: 4,
  linuxThreadId: 0,
  _exit: 1,
  _exitGroup: 1,
  _close: 1,
  closeResourcesAtExit: 0,
  ..._synchronization,
  _notify: 2,
  _tryLock: 1,
  _exchange: 2,
  _futex: 4,
  ..._stackCalls,
  _mapAllocation: 1,
  _map: 6,
  _unmap: 2,
  _protect: 3,
  _signalMask: 4,
  _clone: 3,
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
  final pid = b.call(_processId, []), tid = b.call(linuxThreadId, []);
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
  // EINTR and EAGAIN retry as a wake does. Any other error aborts.
  final changed = f.block(), other = f.block(), failed = f.block()..cold = true;
  b.end = Branch(b.add(EqualI64(result, b.number(-4))), retry, changed.edge());
  changed.end = Branch(
    changed.add(EqualI64(result, changed.number(-11))),
    retry,
    other.edge(),
  );
  other.end = Branch(result, failed.edge(), retry);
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
  final slow = f.block(), done = f.block();
  final lock = start.parameters.single;
  start.end = Branch(start.call(_tryLock, [lock]), slow.edge(), done.edge());
  _contendIn(f, slow, lock, done.edge());
  done.end = Return(done.number(0));
  return f.finish();
}

/// Waits as a contender for a word that an entry found held. Its retries
/// wait on the kernel, so their code needs no line of its own.
LirFunction _contend() {
  final f = WordBuilder(linuxContend), start = f.block(1);
  final slow = f.block()..cold = true, done = f.block();
  final lock = start.parameters.single;
  start.end = Jump(slow.edge());
  _contendIn(f, slow, lock, done.edge(), cold: true);
  done.end = Return(done.number(0));
  return f.finish();
}

/// Marks the held word with two and sleeps until a release hands it over.
void _contendIn(
  WordBuilder f,
  WordBlock slow,
  ValueId lock,
  Edge done, {
  bool cold = false,
}) {
  final wait = f.block()..cold = cold, two = slow.number(2);
  slow.end = Branch(slow.call(_exchange, [lock, two]), wait.edge(), done);
  _sleepOn(f, wait, lock, two, slow.edge());
}

/// An entry that found its word lock held waits here as a contender.
const linuxContend = (library: 'linux', name: 'contend');

/// An entry that released its word lock in line and found that a contender
/// had marked it with two. The decrement left one, so no other entry can
/// take the word until this frees it.
const linuxWakeContender = (library: 'linux', name: 'wakeContender');

/// The calls of a C entry that takes its word lock in line.
const linuxEntryCalls = {linuxContend: 1, linuxWakeContender: 1};

LirFunction _wakeContender() {
  final f = WordBuilder(linuxWakeContender), start = f.block(1);
  final done = f.block();
  final lock = start.parameters.single;
  start.call(_exchange, [lock, start.number(0)]);
  _wakeOne(f, start, lock, done.edge());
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
const linuxRecursiveLock = (library: 'linux', name: 'recursiveLock');
const linuxRecursiveTry = (library: 'linux', name: 'recursiveTry');
const linuxRecursiveUnlock = (library: 'linux', name: 'recursiveUnlock');
const _holder = 8, _nesting = 16;
const linuxRecursiveBytes = _nesting + 8;

LirFunction _enterRecursive({required bool tryOnly}) {
  final f = WordBuilder(tryOnly ? linuxRecursiveTry : linuxRecursiveLock);
  final start = f.block(1), check = f.block(), fail = f.block()..cold = true;
  final lock = start.parameters.single;
  final tid = start.call(linuxThreadId, []);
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
  final f = WordBuilder(linuxRecursiveUnlock);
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
