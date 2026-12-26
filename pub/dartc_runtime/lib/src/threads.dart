part of '../dartc_runtime.dart';

const runRanges = Declaration(library: 'dartc:runtime', name: 'runRanges');
const _serial = Declaration(library: 'dartc:runtime', name: 'serialBatch');
const _submit = Declaration(library: 'dartc:runtime', name: 'submit');
const _stackClaim = Declaration(library: 'dartc:runtime', name: 'claimStack');
const _drain = Declaration(library: 'dartc:runtime', name: 'drain');

/// Whose services a program uses.
enum Host() {
  /// Those of libSystem.
  darwin,

  /// System calls and services of this package.
  linux,

  /// The Windows API and services of this package.
  windows;

  /// Whether this package implements what C programs find in a C library. A
  /// call that fails then gives the negated error, so there is no `errno`.
  bool get hasOwnServices => this != darwin;
}

final synchronizationCalls = {
  abortProcess: 0,
  lockMutex: 1,
  unlockMutex: 1,
  waitCondition: 2,
};

final _teamImports = {
  ...synchronizationCalls,
  wakeAllWaiters: 1,
  wakeWaiter: 1,
  createThread: 4,
  joinThread: 2,
  nativeAllocate: 1,
  nativeFree: 1,
};

/// The same declarations name the imports and check calls in a team.
Map<Declaration, int> threadImports(Host host) {
  if (host == .linux) {
    return {
      ...synchronizationCalls,
      notifyWaiters: 2,
      ...workerStackCalls,
      clockTime: 2,
      _affinity: 3,
      _sysinfo: 1,
      _openAt: 4,
      _readFile: 3,
      _closeFile: 1,
    };
  }
  return {
    ..._teamImports,
    if (host == .darwin) ...{
      _mutexInit: 2,
      _mutexDestroy: 1,
      _condInit: 2,
      _condDestroy: 1,
      _sysctl: 6,
    },
    systemSetting: 1,
    clockTime: 2,
  };
}

/// A record holds an entry, result, upper limit, remaining slice count and
/// scalar arguments. The caller lends it to a batch until completion.
const _action = 0, _result = 8, _upper = 16, _pieces = 24, _args = 32;
const _context = 0, _first = 8, _past = 16, _recordSize = 24;

/// Where those that write a record or read a range find each word.
const jobRecord = (
  action: _action,
  result: _result,
  count: _upper,
  arguments: _args,
);
const rangeRecord = (job: _context, first: _first, past: _past);

/// [maximum] counts extra threads. A caller whose exhausted stack ends only its
/// isolate needs [reservedBytes] before it takes the pool from the others.
List<LirFunction> threadServices({
  required Host host,
  required String Function(Declaration) symbol,
  required int launchNanos,
  required bool persistent,
  required int reservedBytes,
  required int? maximum,
}) => [
  _openPool(host),
  _closePool(persistent, host),
  _growPool(symbol(_serve), host, launchNanos),
  _trimPool(host),
  _workerLoop(),
  _capacityOf(host),
  if (host == .linux) _onlineCpus(),
  if (reservedBytes > 0) _claimStack(_stackClaim, reservedBytes),
  _dispatch(persistent, reserves: reservedBytes > 0),
  _serialBatch(),
  _submitBatch(maximum, persistent, host),
  _drainBatch(host),
];

/// Size each job by complete grains of work. An ordinary call is one
/// indivisible item. The initial demand discounts calls below the cutoff.
LirFunction _dispatch(bool persistent, {required bool reserves}) {
  final f = WordBuilder(runRanges);
  final start = f.block(4), prepare = f.block(3), check = f.block();
  final query = f.block(),
      launch = f.block(),
      serial = f.block(),
      done = f.block();
  final [table, count, base, grain] = start.parameters;
  final zero = start.number(0), one = start.number(1);
  start.jump(prepare, [table, count, base]);
  final [at, left, demand] = prepare.parameters;
  final job = prepare.read(at, 0);
  final size = _max(prepare, zero, prepare.read(job, _upper));
  final pieces = _max(prepare, one, prepare.divided(size, grain));
  prepare.write(job, _pieces, pieces);
  prepare.write(job, _result, zero);
  final requested = prepare.sum(demand, prepare.offset(pieces, -1));
  final remaining = prepare.offset(left, -1);
  prepare.fork(
    remaining,
    prepare.edge([prepare.offset(at, 8), remaining, requested]),
    check.edge(),
  );
  check.branch(check.less(requested, check.number(2)), serial, query);
  if (reserves) query.call(_stackClaim, []);
  final pool = persistent
      ? query.data(threadPool)
      : query.add(StackSpace(threadPoolBytes));
  final opened = persistent
      ? query.read(pool, _opened)
      : query.call(_open, [pool]);
  query.branch(opened, launch, serial);
  final ran = launch.call(_submit, [pool, table, count, requested]);
  if (!persistent) launch.call(closePool, [pool]);
  launch.branch(ran, done, serial);
  serial.end = Return(serial.call(_serial, [table, count]));
  done.end = Return(zero);
  return f.finish();
}

/// An exhausted stack is found here, where nothing is shared yet.
LirFunction _claimStack(Declaration id, int bytes) {
  final f = WordBuilder(id), b = f.block(), zero = b.number(0);
  b.write(b.add(StackSpace(bytes)), 0, zero);
  b.end = Return(zero);
  return f.finish();
}

LirFunction _serialBatch() {
  final f = WordBuilder(_serial), start = f.block(2);
  final run = f.block(2), done = f.block();
  final zero = start.number(0), range = start.add(StackSpace(_recordSize));
  start.write(range, _first, zero);
  start.jump(run, start.parameters);
  final [at, count] = run.parameters;
  final job = run.read(at, 0);
  run.write(range, _context, job);
  run.write(range, _past, run.read(job, _upper));
  run.write(
    job,
    _result,
    run.add(CallAddress(run.read(job, _action), [range])),
  );
  final left = run.offset(count, -1);
  run.fork(left, run.edge([run.offset(at, 8), left]), done.edge());
  done.end = Return(zero);
  return f.finish();
}

ValueId minimum(WordBlock block, ValueId a, ValueId b) =>
    block.choose(block.less(a, b), a, b);

ValueId _max(WordBlock block, ValueId a, ValueId b) =>
    block.choose(block.less(a, b), b, a);

/// Choose a team under both the policy and the amount of useful work.
/// With concurrent submitters the busy pool stays with the current owner.
LirFunction _submitBatch(int? maximum, bool persistent, Host host) {
  final f = WordBuilder(_submit), start = f.block(4);
  final own = f.block(), serial = f.block();
  final [pool, table, count, requested] = start.parameters;
  final zero = start.number(0), one = start.number(1);
  final demand = start.offset(requested, -1);
  final limit = maximum == null
      ? demand
      : minimum(start, demand, start.number(maximum));
  start.lock(pool);
  final unavailable = start.sum(
    start.read(pool, _closing),
    start.read(pool, _busy),
  );
  start.branch(unavailable, serial, own);

  own.write(pool, _busy, one);
  final (size, budget) = persistent
      ? _sampleCapacity(f, own, pool, host)
      : (own, own.call(_capacity, []));
  final target = minimum(size, budget, limit);
  // Retire under pressure. A smaller batch only needs fewer wakeups.
  size.call(_trim, [pool, budget]);
  final live = size.call(_grow, [pool, target]);
  // A failed first creation leaves the entire interval with the caller.
  final publish = f.block(),
      check = f.block(),
      wait = f.block(),
      done = f.block();
  size.branch(live, publish, done);
  final helpers = minimum(publish, live, target);
  publish.write(pool, _permits, helpers);
  final width = publish.offset(helpers, 1);
  // Bound synchronization even for enormous loops. More slices than
  // participants let a faster thread take over work from a slower peer.
  publish.write(pool, _stripes, publish.times(width, publish.number(4)));
  publish.write(pool, _batch, table);
  publish.write(pool, _unclaimed, count);
  publish.write(pool, _outstanding, zero);
  final caller = _publish(f, publish, pool, helpers, live, host);
  // The caller reserves the first slice before releasing the mutex.
  caller.call(_drain, [pool]);
  caller.jump(check);
  check.branch(check.read(pool, _outstanding), wait, done);
  wait.wait(pool, _done);
  wait.jump(check);

  done.write(pool, _batch, zero);
  done.write(pool, _busy, zero);
  done.unlock(pool);
  done.end = Return(live);
  serial.unlock(pool);
  serial.end = Return(zero);
  return f.finish();
}

WordBlock _publish(
  WordBuilder f,
  WordBlock publish,
  ValueId pool,
  ValueId helpers,
  ValueId live,
  Host host,
) {
  if (host == .linux) {
    publish.wake(pool, _ready, limit: helpers);
    return publish;
  }
  final all = f.block(), some = f.block(1), caller = f.block();
  publish.fork(publish.equal(helpers, live), all.edge(), some.edge([helpers]));
  all.wake(pool, _ready);
  all.jump(caller);
  some.call(wakeWaiter, [some.offset(pool, _ready)]);
  final left = some.offset(some.parameters.single, -1);
  some.fork(left, some.edge([left]), caller.edge());
  return caller;
}

/// Claim a suffix under the mutex. The quotient leaves at least one item
/// per remaining slice. A final claim consumes even an indivisible job.
/// Only the worker's private slice and immutable arguments leave the lock.
LirFunction _drainBatch(Host host) {
  final f = WordBuilder(_drain), start = f.block(1);
  final claim = f.block(), advance = f.block(), run = f.block();
  final check = f.block(), signal = f.block(), exit = f.block();
  final pool = start.parameters.single, stripes = start.read(pool, _stripes);
  final range = start.add(StackSpace(_recordSize));
  start.jump(claim);

  final at = claim.read(pool, _batch), job = claim.read(at, 0);
  final end = claim.read(job, _upper);
  final parts = minimum(claim, stripes, claim.read(job, _pieces));
  final size = claim.divided(end, parts);
  final first = claim.minus(end, size);
  claim.write(range, _context, job);
  claim.write(range, _first, first);
  claim.write(range, _past, end);
  claim.write(job, _upper, first);
  final pieces = claim.offset(parts, -1);
  claim.write(job, _pieces, pieces);
  claim.branch(pieces, run, advance);
  advance.write(pool, _batch, advance.offset(at, 8));
  advance.write(
    pool,
    _unclaimed,
    advance.offset(advance.read(pool, _unclaimed), -1),
  );
  advance.jump(run);

  run.write(pool, _outstanding, run.offset(run.read(pool, _outstanding), 1));
  run.unlock(pool);
  final contribution = run.add(CallAddress(run.read(job, _action), [range]));
  run.lock(pool);
  run.write(job, _result, run.sum(run.read(job, _result), contribution));
  final left = run.offset(run.read(pool, _outstanding), -1);
  run.write(pool, _outstanding, left);
  run.branch(run.read(pool, _unclaimed), claim, check);
  check.branch(left, exit, signal);
  if (host == .linux) {
    signal.wake(pool, _done, limit: signal.number(1));
  } else {
    signal.call(wakeWaiter, [signal.offset(pool, _done)]);
  }
  signal.jump(exit);
  exit.end = Return(exit.number(0));
  return f.finish();
}

/// Ordinary calls consume a whole record. A reduction takes the two limits
/// of its assigned interval and returns its contribution to the wrapped sum.
LirFunction workerEntry(
  Declaration entry,
  MirFunction target, {
  bool reduction = false,
}) {
  final builder = WordBuilder(entry);
  final block = builder.block(1);
  final range = block.parameters.single;
  final args = <ValueId>[];
  if (reduction) {
    args.addAll([block.read(range, _past), block.read(range, _first)]);
    if (target.parameters.length == 3) {
      args.add(block.offset(block.read(range, _context), _args));
    }
  } else {
    final record = block.read(range, _context);
    for (var i = 0; i < target.parameters.length; i++) {
      args.add(block.read(record, _args + 8 * i));
    }
  }
  block.end = Return(
    block.add(
      CallDirect(target.declaration, args, signature: target.signature),
    ),
  );
  return builder.finish();
}
