part of '../dartc_runtime.dart';

/// The bodies of what this package asks of a system, for a program that links
/// no C library. A call that fails there gives the negated error.
abstract interface class SystemServices() {
  /// What the bodies call, with how many arguments.
  Map<Declaration, int> get calls;

  /// What builds the body of each service. A service that calls another asks
  /// [symbol] for its name. With [foreign], the program loads libraries of C,
  /// whose memory is that of their C library.
  Map<Declaration, LirFunction Function()> bodies({
    required String Function(Declaration) symbol,
    required bool isCommand,
    required bool foreign,
    required bool workers,
    required bool resources,
  });
}

const systemThreadId = Declaration(library: 'system', name: 'gettid');
const tryMutex = Declaration(library: 'libc', name: 'pthread_mutex_trylock');
const futex = Declaration(library: 'linux', name: 'futex');
const notifyWaiters = Declaration(library: 'linux', name: 'notify');
const exitGroup = Declaration(library: 'linux', name: 'exitGroup');
const mapPages = Declaration(library: 'libc', name: 'mmap');
const discardPages = Declaration(library: 'libc', name: 'madvise');
const protectPages = Declaration(library: 'system', name: 'protect');

/// Takes back on Windows what [protectPages] gave. The addresses stay reserved.
const retirePages = Declaration(library: 'system', name: 'retire');
const cloneThread = Declaration(library: 'linux', name: 'clone');

/// As [cloneThread], with the thread pointer of the new thread.
const cloneWithPointer = Declaration(
  library: 'linux',
  name: 'cloneWithPointer',
);
const mapWorker = Declaration(library: 'linux', name: 'mapWorker');
const unmapWorker = Declaration(library: 'linux', name: 'unmapWorker');
const startWorker = Declaration(library: 'linux', name: 'startWorker');
const joinWorker = Declaration(library: 'linux', name: 'joinWorker');
final workerStackCalls = {
  mapWorker: 0,
  unmapWorker: 1,
  startWorker: 2,
  joinWorker: 1,
};

// One inaccessible guard and one writable stack, each a multiple of every
// supported page size. The top 32 bytes are the worker's join record. The
// driver only sends a helper tasks that fit in a small part of the stack.
const workerGuardBytes = 64 * 1024;

/// A fatal command error and a failed print can both bypass threadMain's
/// return. The owner has joined the current batch before either effect.
/// A hosted process also owes its native libraries their exit handlers.
LirFunction terminateBody(Declaration exit, bool workers, bool resources) {
  final f = WordBuilder(terminateCommand), b = f.block(1);
  if (resources) b.call(closeResourcesAtExit, []);
  if (workers) b.call(closePool, [b.data(threadPool)]);
  b.end = Return(b.call(exit, b.parameters));
  return f.finish();
}

const _waitPrivate = 128;

/// A wait may end before sleeping (the expected value has changed), after a
/// signal, or spuriously. In all three cases the caller retests its predicate.
void sleepOnWord(
  WordBuilder f,
  WordBlock b,
  ValueId address,
  ValueId expected,
  Edge retry, {
  bool shared = false,
}) {
  final zero = b.number(0);
  final result = b.call(futex, [
    address,
    b.number(shared ? 0 : _waitPrivate),
    expected,
    zero,
  ]);
  final ended = f.block()..cold = true, failed = f.block()..cold = true;
  final other = f.block()..cold = true;
  b.fork(result, ended.edge(), retry);
  ended.fork(ended.offset(result, 4), other.edge(), retry); // EINTR
  other.fork(other.offset(result, 11), failed.edge(), retry); // EAGAIN
  failed.end = Return(failed.call(abortProcess, []));
}

/// An entry that found its word lock held waits here as a contender.
const linuxContend = Declaration(library: 'linux', name: 'contend');

/// An entry that released its word lock in line and found that a contender
/// had marked it with two. The decrement left one, so no other entry can
/// take the word until this frees it.
const linuxWakeContender = Declaration(library: 'linux', name: 'wakeContender');

/// The calls of a C entry that takes its word lock in line.
final linuxEntryCalls = {linuxContend: 1, linuxWakeContender: 1};

// A C entry may synchronously return through another export of this
// image before its first call has finished. The low word remains the
// ordinary waitable mutex. Only its live owner can observe a matching
// thread identity. It alone touches the depth of the nested calls.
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

LirFunction enterRecursive({required bool tryOnly, bool hostTLS = false}) {
  final f = WordBuilder(tryOnly ? systemRecursiveTry : systemRecursiveLock);
  final start = f.block(1), check = f.block(), fail = f.block()..cold = true;
  final lock = start.parameters.single;
  // A host with TLS already gives each thread a distinct nonzero address.
  // Without it a denied syscall cannot identify an owner.
  final tid = hostTLS
      ? start.add(ThreadPointer())
      : start.call(systemThreadId, []);
  if (hostTLS) {
    start.branch(tid, check, fail);
  } else {
    start.branch(start.less(tid, start.number(1)), fail, check);
  }
  fail.end = Return(fail.call(abortProcess, []));
  final nested = f.block(), take = f.block(), acquired = f.block();
  final owner = check.offset(lock, _holder);
  final current = check.add(AcquireWord(owner));
  check.branch(check.equal(tid, current), nested, take);
  nested.write(lock, _nesting, nested.offset(nested.read(lock, _nesting), 1));
  nested.end = Return(nested.number(0));
  if (tryOnly) {
    final busy = f.block();
    take.branch(take.call(tryMutex, [lock]), busy, acquired);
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

LirFunction leaveRecursive() {
  final f = WordBuilder(systemRecursiveUnlock);
  final start = f.block(1), nested = f.block(), release = f.block();
  final lock = start.parameters.single;
  final depth = start.read(lock, _nesting);
  start.branch(depth, nested, release);
  nested
    ..write(lock, _nesting, nested.offset(depth, -1))
    ..end = Return(nested.number(0));
  // Clear identity before another thread can acquire the mutex.
  release
    ..add(ReleaseWord(release.offset(lock, _holder), release.number(0)))
    ..end = Return(release.call(unlockMutex, [lock]));
  return f.finish();
}

/// The library that names the functions of the Windows API in a program.
const windowsLibrary = 'windows';

/// A function of the Windows API or of the C runtime that Windows has.
Declaration windowsFunction(String name) =>
    Declaration(library: windowsLibrary, name: name);

/// Why the last call of this thread to the Windows API failed.
final windowsLastError = windowsFunction('GetLastError');
final windowsCreateThread = windowsFunction('CreateThread');
final windowsCloseHandle = windowsFunction('CloseHandle');
final windowsExitThread = windowsFunction('ExitThread');

/// How Windows tells a reader that is gone, by every service that writes.
const windowsBrokenPipe = 109;
