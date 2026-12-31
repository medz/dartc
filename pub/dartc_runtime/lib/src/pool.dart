part of '../dartc_runtime.dart';

const _mutexInit = Declaration(library: 'libc', name: 'pthread_mutex_init');
const _mutexDestroy = Declaration(
  library: 'libc',
  name: 'pthread_mutex_destroy',
);
const lockMutex = Declaration(library: 'libc', name: 'pthread_mutex_lock');
const unlockMutex = Declaration(library: 'libc', name: 'pthread_mutex_unlock');
const _condInit = Declaration(library: 'libc', name: 'pthread_cond_init');
const _condDestroy = Declaration(library: 'libc', name: 'pthread_cond_destroy');
const waitCondition = Declaration(library: 'libc', name: 'pthread_cond_wait');
const wakeAllWaiters = Declaration(
  library: 'libc',
  name: 'pthread_cond_broadcast',
);
const wakeWaiter = Declaration(library: 'libc', name: 'pthread_cond_signal');
const createThread = Declaration(library: 'libc', name: 'pthread_create');
const joinThread = Declaration(library: 'libc', name: 'pthread_join');
const abortProcess = Declaration(library: 'libc', name: 'abort');
const onProcessExit = Declaration(library: 'libc', name: '__cxa_atexit');

const openPool = Declaration(library: 'dartc:runtime', name: 'openPool');
const closePool = Declaration(library: 'dartc:runtime', name: 'closePool');
const _grow = Declaration(library: 'dartc:runtime', name: 'growPool');
const _trim = Declaration(library: 'dartc:runtime', name: 'trimPool');
const poolWorker = Declaration(library: 'dartc:runtime', name: 'worker');

/// A process owns one pool. A C caller lends its pool only until it returns.
const threadPool = 'dartc.pool';
const threadMain = Declaration(library: 'dartc:runtime', name: 'threadMain');
const threadBody = Declaration(library: 'dartc:runtime', name: 'threadBody');

const threadPoolBytes = 8 * poolWords;
const workerHandle = workerPlace, workerNodeBytes = workerBytes;

extension WordCode on WordBlock {
  ValueId read(ValueId base, int at) => add(LoadWord(base, .word, at));

  void write(ValueId base, int at, ValueId value) =>
      add(StoreWord(base, value, .word, at));

  ValueId call(Declaration target, List<ValueId> args) =>
      add(CallDirect(target, args));

  ValueId status(Declaration target, List<ValueId> args) =>
      add(ZeroExtendI32(call(target, args)));

  void lock(ValueId pool) => call(lockMutex, [pool]);
  void unlock(ValueId pool) => call(unlockMutex, [pool]);
  void wait(ValueId pool, int condition) =>
      call(waitCondition, [offset(pool, condition), pool]);
  void wake(ValueId pool, int condition, {ValueId? limit}) => call(
    limit == null ? wakeAllWaiters : notifyWaiters,
    [offset(pool, condition), ?limit],
  );
}

/// A command that ends through a service of its own closes the pool there or
/// here. On Darwin the C library can end the process without returning from
/// main, so cleanup is an exit handler.
LirFunction threadEntry(
  String Function(Declaration) symbol, {
  required Host host,
}) {
  final f = WordBuilder(threadMain), start = f.block(2);
  final pool = start.data(threadPool);
  if (host.hasOwnServices) {
    start.call(openPool, [pool]);
    final status = start.call(threadBody, start.parameters);
    start.call(closePool, [pool]);
    start.end = Return(status);
    return f.finish();
  }
  final open = f.block(), main = f.block();
  final close = start.data(symbol(closePool));
  final status = start.status(onProcessExit, [close, pool, start.number(0)]);
  start.branch(status, main, open);
  open.call(openPool, [pool]);
  open.jump(main);
  main.end = Return(main.call(threadBody, start.parameters));
  return f.finish();
}
