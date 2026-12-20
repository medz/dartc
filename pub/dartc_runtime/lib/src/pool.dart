part of '../dartc_runtime.dart';

const _mutexInit = (library: 'libc', name: 'pthread_mutex_init');
const _mutexDestroy = (library: 'libc', name: 'pthread_mutex_destroy');
const _mutexLock = (library: 'libc', name: 'pthread_mutex_lock');
const _mutexUnlock = (library: 'libc', name: 'pthread_mutex_unlock');
const _condInit = (library: 'libc', name: 'pthread_cond_init');
const _condDestroy = (library: 'libc', name: 'pthread_cond_destroy');
const _wait = (library: 'libc', name: 'pthread_cond_wait');
const _wake = (library: 'libc', name: 'pthread_cond_broadcast');
const _signal = (library: 'libc', name: 'pthread_cond_signal');
const _create = (library: 'libc', name: 'pthread_create');
const _join = (library: 'libc', name: 'pthread_join');
const _abortProcess = (library: 'libc', name: 'abort');
const onProcessExit = (library: 'libc', name: '__cxa_atexit');

const _open = (library: 'dartc:runtime', name: 'openPool');
const _close = (library: 'dartc:runtime', name: 'closePool');
const _grow = (library: 'dartc:runtime', name: 'growPool');
const _trim = (library: 'dartc:runtime', name: 'trimPool');
const _serve = (library: 'dartc:runtime', name: 'worker');

/// A process owns one pool. A C caller lends its pool only until it returns.
const threadPool = 'dartc.pool';
const threadMain = (library: 'dartc:runtime', name: 'threadMain');
const threadFinish = (library: 'dartc:runtime', name: 'threadFinish');
const threadBody = (library: 'dartc:runtime', name: 'threadBody');

// pthread_mutex_t takes up to 64 bytes and pthread_cond_t 48 on these ABIs.
// One mutex at the base protects all fields, including worker retirement.
const _ready = 64, _done = 112;
const _opened = 160, _closing = 168, _busy = 176;
const _head = 184, _live = 192;
const _batch = 200, _unclaimed = 208, _outstanding = 216, _stripes = 224;
const _permits = 232, _nextSample = 240, _available = 248;
const threadPoolBytes = 256;

// Joinable workers in reverse creation order.
const _owner = 0, _link = 8, _handle = 16, _retire = 24, _nodeBytes = 32;

extension _PoolCode on WordBlock {
  ValueId read(ValueId base, int at) => add(LoadWord(base, .word, at));

  void write(ValueId base, int at, ValueId value) =>
      add(StoreWord(base, value, .word, at));

  ValueId call(Declaration target, List<ValueId> args) =>
      add(CallDirect(target, args));

  ValueId status(Declaration target, List<ValueId> args) =>
      add(ZeroExtendI32(call(target, args)));

  void lock(ValueId pool) => call(_mutexLock, [pool]);
  void unlock(ValueId pool) => call(_mutexUnlock, [pool]);
  void wait(ValueId pool, int condition) =>
      call(_wait, [offset(pool, condition), pool]);
  void wake(ValueId pool, int condition, {ValueId? limit}) =>
      call(limit == null ? _wake : _notify, [offset(pool, condition), ?limit]);
}

/// A closed Linux command owns the entire lifetime. A hosted process can
/// terminate through its host without returning from main. Its cleanup runs
/// through DT_FINI on Linux and a registered exit handler on Darwin.
LirFunction threadEntry(
  String Function(Declaration) symbol, {
  required bool linux,
  required bool hosted,
}) {
  final f = WordBuilder(threadMain), start = f.block(2);
  final pool = start.add(DataAddress(threadPool));
  if (linux) {
    start.call(_open, [pool]);
    final status = start.call(threadBody, start.parameters);
    if (!hosted) start.call(_close, [pool]);
    start.end = Return(status);
    return f.finish();
  }
  final open = f.block(), main = f.block();
  final close = start.add(DataAddress(symbol(_close)));
  final status = start.status(onProcessExit, [close, pool, start.number(0)]);
  start.end = Branch(status, main.edge(), open.edge());
  open.call(_open, [pool]);
  open.end = Jump(main.edge());
  main.end = Return(main.call(threadBody, start.parameters));
  return f.finish();
}

LirFunction finishThreads() {
  final f = WordBuilder(threadFinish), start = f.block();
  start.end = Return(start.call(_close, [start.add(DataAddress(threadPool))]));
  return f.finish();
}

LirFunction _openPool(WorkerHost host) {
  final f = WordBuilder(_open), start = f.block(1);
  final pool = start.parameters.single, zero = start.number(0);
  if (host == .linux) {
    // An unlocked futex and two empty waiter lists own no kernel resources.
    for (final field in [
      0,
      _ready,
      _done,
      _closing,
      _busy,
      _head,
      _live,
      _unclaimed,
    ]) {
      start.write(pool, field, zero);
    }
    final one = start.number(1);
    start.write(pool, _opened, one);
    start.end = Return(one);
    return f.finish();
  }
  final work = f.block(), done = f.block(), init = f.block();
  final dropWork = f.block(), dropLock = f.block(), fail = f.block();
  start.write(pool, _opened, zero);
  start.end = Branch(
    start.status(_mutexInit, [pool, zero]),
    fail.edge(),
    work.edge(),
  );
  final ready = work.offset(pool, _ready);
  work.end = Branch(
    work.status(_condInit, [ready, zero]),
    dropLock.edge(),
    done.edge(),
  );
  done.end = Branch(
    done.status(_condInit, [done.offset(pool, _done), zero]),
    dropWork.edge(),
    init.edge(),
  );
  for (final field in [_closing, _busy, _head, _live, _unclaimed]) {
    init.write(pool, field, zero);
  }
  final one = init.number(1);
  init.write(pool, _opened, one);
  init.end = Return(one);
  dropWork.call(_condDestroy, [ready]);
  dropWork.end = Jump(dropLock.edge());
  dropLock.call(_mutexDestroy, [pool]);
  dropLock.end = Jump(fail.edge());
  fail.end = Return(zero);
  return f.finish();
}

/// Join idle workers. Process termination must not wait for a computation
/// still running in another isolate. A returning C call always owns its pool.
LirFunction _closePool(bool persistent, WorkerHost host) {
  final f = WordBuilder(_close), start = f.block(1);
  final stop = f.block(),
      shutdown = f.block(),
      unlock = f.block(),
      done = f.block();
  final pool = start.parameters.single, zero = start.number(0);
  start.end = Branch(start.read(pool, _opened), stop.edge(), done.edge());
  stop.lock(pool);
  stop.write(pool, _closing, stop.number(1));
  stop.end = Branch(stop.read(pool, _busy), unlock.edge(), shutdown.edge());
  shutdown.call(_trim, [pool, zero]);
  shutdown.end = Jump(unlock.edge());
  unlock.unlock(pool);
  // The process lock stays valid for concurrent callers until process exit.
  if (!persistent && host == .darwin) {
    unlock.call(_condDestroy, [unlock.offset(pool, _done)]);
    unlock.call(_condDestroy, [unlock.offset(pool, _ready)]);
    unlock.call(_mutexDestroy, [pool]);
  }
  unlock.end = Jump(done.edge());
  done.end = Return(zero);
  return f.finish();
}

/// Grow only while there is useful work. On a failed start the owner
/// still has every item, and can run them all without publishing the batch.
LirFunction _growPool(
  String entry,
  WorkerHost host,
  int resident,
  int? launchNanos,
) {
  final f = WordBuilder(_grow), start = f.block(2);
  final check = f.block(1), allocate = f.block(), spawn = f.block();
  final add = f.block(), release = f.block(), done = f.block();
  final [pool, target] = start.parameters;
  final zero = start.number(0);
  start.end = Jump(check.edge([target]));
  final limit = check.parameters.single;
  final live = check.read(pool, _live);
  check.end = Branch(
    check.add(SignedLessI64(live, limit)),
    allocate.edge(),
    done.edge(),
  );
  final kernel = host == .linux;
  final node = kernel
      ? allocate.call(_mapWorker, [])
      : allocate.call(nativeAllocate, [allocate.number(_nodeBytes)]);
  allocate.end = Branch(node, spawn.edge(), done.edge());
  spawn.write(node, _owner, pool);
  spawn.write(node, _link, spawn.read(pool, _head));
  spawn.write(node, _retire, zero);
  final before = launchNanos == null ? null : _now(spawn, host != .darwin);
  final status = spawn.status(kernel ? _startWorker : _create, [
    if (!kernel) ...[spawn.offset(node, _handle), zero],
    spawn.add(DataAddress(entry)),
    node,
  ]);
  spawn.end = Branch(status, release.edge(), add.edge());
  release.call(kernel ? _unmapWorker : nativeFree, [node]);
  release.end = Jump(done.edge());
  add.write(pool, _head, node);
  final count = add.offset(live, 1);
  add.write(pool, _live, count);
  if (before != null) {
    final slow = add.add(
      SignedLessI64(
        add.offset(before, launchNanos!),
        _now(add, host != .darwin),
      ),
    );
    // A slow start lowers the limit for the rest of this expansion.
    final floor = resident == 0 ? zero : _min(add, limit, add.number(resident));
    add.end = Jump(check.edge([add.add(SelectI64(slow, floor, limit))]));
  } else {
    add.end = Jump(check.edge([limit]));
  }
  done.end = Return(done.read(pool, _live));
  return f.finish();
}

/// Mark all departing workers under the mutex, then join without holding
/// it. Only the batch owner can resize, and no slice is outstanding here.
LirFunction _trimPool(WorkerHost host) {
  final f = WordBuilder(_trim), start = f.block(2);
  final mark = f.block(2), stop = f.block(), signal = f.block();
  final join = f.block(1), release = f.block(), failed = f.block();
  final lock = f.block(), done = f.block();
  final [pool, keep] = start.parameters;
  final live = start.read(pool, _live), head = start.read(pool, _head);
  final zero = start.number(0);
  start.end = Branch(
    start.add(SignedLessI64(keep, live)),
    mark.edge([head, live]),
    done.edge(),
  );
  final [node, count] = mark.parameters;
  mark.end = Branch(
    mark.add(SignedLessI64(keep, count)),
    stop.edge(),
    signal.edge(),
  );
  stop.write(node, _retire, stop.number(1));
  stop.end = Jump(mark.edge([stop.read(node, _link), stop.offset(count, -1)]));
  signal.write(pool, _head, node);
  signal.write(pool, _live, count);
  signal.wake(pool, _ready, limit: host == .linux ? live : null);
  signal.unlock(pool);
  signal.end = Jump(join.edge([head]));
  final worker = join.parameters.single;
  final kernel = host == .linux;
  final error = kernel
      ? join.status(_joinWorker, [worker])
      : join.status(_join, [join.read(worker, _handle), zero]);
  join.end = Branch(error, failed.edge(), release.edge());
  failed.end = Return(failed.call(_abortProcess, []));
  final next = release.read(worker, _link);
  release.call(kernel ? _unmapWorker : nativeFree, [worker]);
  release.end = Branch(
    release.add(EqualI64(next, node)),
    lock.edge(),
    join.edge([next]),
  );
  lock.lock(pool);
  lock.end = Jump(done.edge());
  done.end = Return(zero);
  return f.finish();
}

/// Waiting workers keep no reference to caller memory across batches.
LirFunction _workerLoop() {
  final f = WordBuilder(_serve), start = f.block(1);
  final check = f.block(),
      ready = f.block(),
      admit = f.block(),
      wait = f.block();
  final run = f.block(), exit = f.block();
  final node = start.parameters.single, pool = start.read(node, _owner);
  start.lock(pool);
  start.end = Jump(check.edge());
  check.end = Branch(check.read(node, _retire), exit.edge(), ready.edge());
  ready.end = Branch(ready.read(pool, _unclaimed), admit.edge(), wait.edge());
  final permits = admit.read(pool, _permits);
  admit.end = Branch(permits, run.edge(), wait.edge());
  wait.wait(pool, _ready);
  wait.end = Jump(check.edge());
  run.write(pool, _permits, run.offset(permits, -1));
  run.call(_drain, [pool]);
  run.end = Jump(check.edge());
  exit.unlock(pool);
  exit.end = Return(exit.number(0));
  return f.finish();
}
