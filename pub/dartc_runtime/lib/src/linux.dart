part of '../dartc_runtime.dart';

const systemThreadId = Declaration(library: 'system', name: 'gettid');
const _processId = Declaration(library: 'linux', name: 'getpid');
const _sendSignal = Declaration(library: 'linux', name: 'tgkill');
const _signalAction = Declaration(library: 'libc', name: 'rt_sigaction');
const _tryLock = Declaration(library: 'libc', name: 'pthread_mutex_trylock');
const _exchange = Declaration(library: 'linux', name: 'exchange');
const _futex = Declaration(library: 'linux', name: 'futex');
const _notify = Declaration(library: 'linux', name: 'notify');

/// Only these services can extend the worker dispatcher's call stack.
/// All their other calls are frameless leaves.
final _linuxWorkerServices = {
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
  linuxContend: _contend,
  linuxWakeContender: _wakeContender,
  // A foreign library can return a pointer for a process free or consume
  // one from a process malloc. Never cross allocator families.
  if (!foreign) ...{nativeAllocate: _reserveNative, nativeFree: _releaseNative},
  if (workers || resources || foreign)
    terminateCommand: () =>
        _terminate(foreign ? _exit : _exitGroup, workers, resources),
};

const _exitGroup = Declaration(library: 'linux', name: 'exitGroup');
const _exit = Declaration(library: 'libc', name: 'exit');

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

/// The lock, the freed blocks and the balance of each power of two.
const _sizes = 'linux.sizes', _maxKept = 1 << 25;
const _blocks = 8, _balance = 16;

/// Smaller blocks share a page.
const _page = 4096;

/// Every block has its extent and its class right before the result, so that
/// even a request for nothing can be freed. In a freed block the address of the
/// next one takes the place of the class. Above [_maxKept] a block is a mapping
/// of its own. Up to it the extent is a power of two, whose freed blocks serve
/// the next requests.
///
/// Blocks that share a page stay with the program. Of the others it keeps at
/// most one more than are in use, so their mappings are never more than twice
/// what is in use and one block. The balance is the number in use less the
/// number kept.
///
/// A stack that ends in here leaves no lock behind, since taking a lock needs
/// at least the stack of all that is called until its release.
LirFunction _reserveNative() {
  final f = WordBuilder(nativeAllocate), start = f.block(1);
  final find = f.block(), kept = f.block(), refill = f.block();
  final carve = f.block(1), take = f.block(2), leave = f.block(1);
  final fail = f.block();
  final bytes = start.offset(start.parameters.single, _header);
  start.end = Branch(
    start.add(SignedLessI64(bytes, start.number(_header))),
    fail.edge(),
    find.edge(),
  );
  fail.end = Return(fail.number(0));

  // The class at zero has a larger block only until it is taken below.
  final large = find.add(UnsignedLessI64(find.number(_maxKept), bytes));
  final least = find.number(2 * _header - 1);
  final last = find.add(OrI64(find.offset(bytes, -1), least));
  final power = find.add(
    SubI64(find.number(64), find.add(CountZerosI64(last))),
  );
  final rounded = find.add(ShiftLeftI64(find.number(1), power));
  final extent = find.add(SelectI64(large, bytes, rounded));
  final size = _classOf(
    find,
    find.add(SelectI64(large, find.number(0), power)),
  );
  find.lock(size);
  final first = find.read(size, _blocks);
  find.end = Branch(first, kept.edge(), refill.edge());
  kept.end = Jump(take.edge([first, kept.number(2)]));

  final page = refill.number(_page);
  final room = refill.add(
    SelectI64(refill.add(UnsignedLessI64(extent, page)), page, extent),
  );
  final base = _mapPrivate(refill, room);
  refill.end = Branch(
    refill.offset(base, 1),
    carve.edge([base]),
    leave.edge([refill.number(0)]),
  );
  final at = carve.parameters.single;
  final next = carve.add(AddI64(at, extent));
  final end = carve.add(AddI64(base, room));
  final more = carve.add(UnsignedLessI64(next, end));
  carve
    ..write(at, 0, extent)
    ..write(at, 8, carve.add(SelectI64(more, next, carve.number(0))))
    ..end = Branch(
      more,
      carve.edge([next]),
      take.edge([base, carve.number(1)]),
    );
  final [block, change] = take.parameters;
  take
    ..write(size, _blocks, take.read(block, 8))
    ..write(block, 8, size)
    ..write(size, _balance, take.add(AddI64(take.read(size, _balance), change)))
    ..end = Jump(leave.edge([take.offset(block, _header)]));
  leave
    ..unlock(size)
    ..end = Return(leave.parameters.single);
  return f.finish();
}

LirFunction _releaseNative() {
  final f = WordBuilder(nativeFree), start = f.block(1);
  final live = f.block(), large = f.block(), keep = f.block();
  final check = f.block(2), unmap = f.block(), kept = f.block();
  final done = f.block();
  final address = start.parameters.single;
  start.end = Branch(address, live.edge(), done.edge());
  final base = live.offset(address, -_header);
  final extent = live.read(base, 0);
  live.end = Branch(
    live.add(UnsignedLessI64(live.number(_maxKept), extent)),
    large.edge(),
    keep.edge(),
  );
  large.end = Return(large.call(_unmap, [base, extent]));
  final size = keep.read(base, 8);
  keep
    ..lock(size)
    ..write(base, 8, keep.read(size, _blocks))
    ..end = Jump(
      check.edge([base, keep.offset(keep.read(size, _balance), -2)]),
    );
  final [first, balance] = check.parameters;
  final isSpare = check.add(
    AndI64(
      check.add(SignedLessI64(balance, check.number(-1))),
      check.add(UnsignedLessI64(check.number(_page - 1), extent)),
    ),
  );
  check.end = Branch(isSpare, unmap.edge(), kept.edge());
  final next = unmap.read(first, 8);
  unmap
    ..call(_unmap, [first, extent])
    ..end = Jump(check.edge([next, unmap.offset(balance, 1)]));
  kept
    ..write(size, _blocks, first)
    ..write(size, _balance, balance)
    ..unlock(size)
    ..end = Jump(done.edge());
  // The C release function returns void.
  done.end = Return(done.number(0));
  return f.finish();
}

ValueId _classOf(WordBlock block, ValueId power) => block.add(
  AddI64(
    block.add(DataAddress(_sizes)),
    block.add(MulI64(power, block.number(24))),
  ),
);

final linuxServiceCalls = {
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
  final ended = f.block()..cold = true, failed = f.block()..cold = true;
  final other = f.block()..cold = true;
  b.end = Branch(result, ended.edge(), retry);
  ended.end = Branch(ended.offset(result, 4), other.edge(), retry); // EINTR
  other.end = Branch(other.offset(result, 11), failed.edge(), retry); // EAGAIN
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
/// contender. The first try can replace two with one, but one that fails is
/// followed by a second, which takes or marks the lock with two before this
/// sleeps. So no wake is lost.
LirFunction _lockWord() {
  final f = WordBuilder(_mutexLock), start = f.block(1);
  final take = f.block(1), held = f.block(), wait = f.block();
  final done = f.block();
  final lock = start.parameters.single, two = start.number(2);
  start.end = Jump(take.edge([start.number(1)]));
  final state = take.parameters.single;
  take.end = Branch(
    take.call(_exchange, [lock, state]),
    held.edge(),
    done.edge(),
  );
  held.end = Branch(held.offset(state, -2), take.edge([two]), wait.edge());
  _sleepOn(f, wait, lock, two, take.edge([two]));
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

/// Waits as a contender for a word that an entry found held. It marks the
/// word with two and sleeps until a release hands it over. Its retries wait
/// on the kernel, so their code needs no line of its own.
LirFunction _contend() {
  final f = WordBuilder(linuxContend), start = f.block(1);
  final slow = f.block()..cold = true, wait = f.block()..cold = true;
  final done = f.block();
  final lock = start.parameters.single;
  start.end = Jump(slow.edge());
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

/// An entry that found its word lock held waits here as a contender.
const linuxContend = Declaration(library: 'linux', name: 'contend');

/// An entry that released its word lock in line and found that a contender
/// had marked it with two. The decrement left one, so no other entry can
/// take the word until this frees it.
const linuxWakeContender = Declaration(library: 'linux', name: 'wakeContender');

/// The calls of a C entry that takes its word lock in line.
final linuxEntryCalls = {linuxContend: 1, linuxWakeContender: 1};

LirFunction _wakeContender() {
  final f = WordBuilder(linuxWakeContender), start = f.block(1);
  final done = f.block();
  final lock = start.parameters.single;
  start.call(_exchange, [lock, start.number(0)]);
  _wakeOne(f, start, lock, done.edge());
  done.end = Return(done.number(0));
  return f.finish();
}

// A C entry may synchronously return through another export of this
// image before its first call has finished. The low word remains the
// ordinary waitable mutex. Only its live owner can observe a matching
// kernel TID. It alone touches the depth of the nested calls.
const systemRecursiveLock = Declaration(
  library: 'system',
  name: 'recursiveLock',
);
const systemRecursiveTry = Declaration(library: 'system', name: 'recursiveTry');
const systemRecursiveUnlock = Declaration(
  library: 'system',
  name: 'recursiveUnlock',
);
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
