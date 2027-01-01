part of '../../services.dart';

const _processId = Declaration(library: 'linux', name: 'getpid');
const _sendSignal = Declaration(library: 'linux', name: 'tgkill');
const _signalAction = Declaration(library: 'libc', name: 'rt_sigaction');
const _exchange = Declaration(library: 'linux', name: 'exchange');

/// Only these services can extend the worker dispatcher's call stack.
/// All their other calls are frameless leaves.
final _linuxWorkerServices = {
  abortProcess: _abortLinux,
  lockMutex: _lockWord,
  unlockMutex: _unlockWord,
  waitCondition: _waitOnQueue,
  notifyWaiters: _notifyWaiters,
  mapWorker: _reserveWorker,
  unmapWorker: _releaseWorker,
  startWorker: _launchWorker,
  joinWorker: _awaitWorker,
};

/// What a closed Linux image has in place of a C library. [clock] names the
/// function of the kernel's library that reads clocks.
final class LinuxServices(final String clock) implements SystemServices {
  @override
  Map<Declaration, int> get calls => _serviceCalls;

  @override
  Map<Declaration, LirFunction Function()> bodies({
    required String Function(Declaration) symbol,
    required bool isCommand,
    required bool foreign,
    required bool workers,
    required bool resources,
  }) => _services(
    symbol: symbol,
    clock: isCommand ? clock : null,
    foreign: foreign,
    workers: workers,
    resources: resources,
  );
}

/// Private implementations for callers inside a closed Linux image. The
/// containing C process owns any pthread objects it uses independently.
/// [clock] names the function of the kernel's library that reads clocks, for
/// a program that keeps its initial stack to find it.
Map<Declaration, LirFunction Function()> _services({
  required String Function(Declaration) symbol,
  required String? clock,
  required bool foreign,
  required bool workers,
  required bool resources,
}) => {
  ..._linuxWorkerServices,
  if (clock != null) ...{
    clockTime: _readLinuxClock,
    _findClock: () => _searchLinuxClock(symbol, clock),
  },
  systemRecursiveLock: () => enterRecursive(tryOnly: false, hostTLS: foreign),
  systemRecursiveTry: () => enterRecursive(tryOnly: true, hostTLS: foreign),
  systemRecursiveUnlock: leaveRecursive,
  linuxContend: _contend,
  linuxWakeContender: _wakeContender,
  // A foreign library can return a pointer for a process free or consume
  // one from a process malloc. Never cross allocator families.
  if (!foreign) ...{
    nativeAllocate: _reserveNative,
    _allocateCleared: _reserveCleared,
    nativeFree: _releaseNative,
  },
  if (workers || resources || foreign)
    terminateCommand: () =>
        terminateBody(foreign ? _exit : exitGroup, workers, resources),
};

const _exit = Declaration(library: 'libc', name: 'exit');

const _allocateCleared = Declaration(library: 'libc', name: 'calloc');
const _fill = Declaration(library: 'libc', name: 'memset');

const _header = 16;

ValueId _mapPrivate(WordBlock block, ValueId bytes) {
  final zero = block.number(0);
  return block.call(mapPages, [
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

/// As C has it: for a number of elements of some size. Blocks that served others
/// hold what these left, and only a mapping of its own is always new.
LirFunction _reserveCleared() {
  final f = WordBuilder(_allocateCleared), start = f.block(2);
  final fits = f.block(), got = f.block(), used = f.block(), done = f.block(1);
  final [count, size] = start.parameters;
  final zero = start.number(0);
  final bytes = start.add(MulI64(count, size));
  final more = start.add(MultiplyHighI64(count, size));
  start.end = Branch(more, done.edge([zero]), fits.edge());
  final block = fits.call(nativeAllocate, [bytes]);
  fits.end = Branch(block, got.edge(), done.edge([block]));
  final extent = got.read(block, -_header);
  got.end = Branch(
    got.add(UnsignedLessI64(got.number(_maxKept), extent)),
    done.edge([block]),
    used.edge(),
  );
  used
    ..call(_fill, [block, zero, bytes])
    ..end = Jump(done.edge([block]));
  done.end = Return(done.parameters.single);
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
  large.end = Return(large.call(unmapPages, [base, extent]));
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
    ..call(unmapPages, [first, extent])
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

final _serviceCalls = {
  _processId: 0,
  _sendSignal: 3,
  _signalAction: 4,
  systemThreadId: 0,
  _exit: 1,
  exitGroup: 1,
  closePool: 1,
  closeResourcesAtExit: 0,
  ...synchronizationCalls,
  notifyWaiters: 2,
  tryMutex: 1,
  _exchange: 2,
  futex: 4,
  ...workerStackCalls,
  mapPages: 6,
  unmapPages: 2,
  discardPages: 3,
  protectPages: 3,
  _signalMask: 4,
  cloneThread: 3,
  cloneWithPointer: 4,
  _findClock: 0,
  nativeAllocate: 1,
  _allocateCleared: 2,
  _fill: 3,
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
  b.end = Return(b.call(exitGroup, [b.number(128 + sigabrt)]));
  return f.finish();
}

const _wakePrivate = 129;

void _wakeOne(WordBuilder f, WordBlock b, ValueId address, Edge next) {
  final zero = b.number(0);
  final result = b.call(futex, [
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
  final f = WordBuilder(lockMutex), start = f.block(1);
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
  sleepOnWord(f, wait, lock, two, take.edge([two]));
  done.end = Return(done.number(0));
  return f.finish();
}

LirFunction _unlockWord() {
  final f = WordBuilder(unlockMutex), start = f.block(1);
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
  sleepOnWord(f, wait, lock, two, slow.edge());
  done.end = Return(done.number(0));
  return f.finish();
}

LirFunction _wakeContender() {
  final f = WordBuilder(linuxWakeContender), start = f.block(1);
  final done = f.block();
  final lock = start.parameters.single;
  start.call(_exchange, [lock, start.number(0)]);
  _wakeOne(f, start, lock, done.edge());
  done.end = Return(done.number(0));
  return f.finish();
}

/// The pool mutex protects a chain of sleeping frames. Each waiter has its
/// own single-use futex. A notification cannot wrap around while a worker
/// is descheduled, even if the owner completes arbitrarily many batches.
LirFunction _waitOnQueue() {
  final f = WordBuilder(waitCondition), start = f.block(2);
  final sleep = f.block(), reacquire = f.block(), done = f.block();
  final [queue, lock] = start.parameters;
  final node = start.add(StackSpace(16)), zero = start.number(0);
  start.write(node, 0, zero);
  start.write(node, 8, start.read(queue, 0));
  start.write(queue, 0, node);
  start.end = Jump(sleep.edge());
  sleep.unlock(lock);
  sleepOnWord(f, sleep, node, zero, reacquire.edge());
  reacquire.lock(lock);
  reacquire.end = Branch(reacquire.read(node, 0), done.edge(), sleep.edge());
  done.end = Return(zero);
  return f.finish();
}

/// The owner publishes the number of helpers it can admit. During trimming
/// every worker is eligible for a wake, including the ones about to exit.
/// No new frame can enter this list until the caller releases the mutex.
LirFunction _notifyWaiters() {
  final f = WordBuilder(notifyWaiters), start = f.block(2);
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
