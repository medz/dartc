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
Map<Declaration, int> threadImports({
  required Host host,
  required bool adaptive,
}) {
  if (host == .linux) {
    return {
      ...synchronizationCalls,
      notifyWaiters: 2,
      ...workerStackCalls,
      if (adaptive) ...{
        clockTime: 2,
        _affinity: 3,
        _sysinfo: 1,
        _openAt: 4,
        _readFile: 3,
        _closeFile: 1,
      },
    };
  }
  return {
    ..._teamImports,
    if (host == .darwin) ...{
      _mutexInit: 2,
      _mutexDestroy: 1,
      _condInit: 2,
      _condDestroy: 1,
      if (adaptive) _sysctl: 6,
    },
    if (adaptive) ...{systemSetting: 1, clockTime: 2},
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

/// [resident] and [maximum] count extra threads. Fixed teams need neither
/// pressure sampling nor clock queries. A caller whose exhausted stack ends only
/// its isolate needs [reservedBytes] before it takes the pool from the others.
List<LirFunction> threadServices({
  required Host host,
  required String Function(Declaration) symbol,
  required int launchNanos,
  required bool persistent,
  required int reservedBytes,
  required int resident,
  required int? maximum,
}) => [
  _openPool(host),
  _closePool(persistent, host),
  _growPool(
    symbol(_serve),
    host,
    resident,
    maximum == resident ? null : launchNanos,
  ),
  _trimPool(host),
  _workerLoop(),
  if (maximum != resident) _capacityOf(host),
  if (maximum != resident && host == .linux) _onlineCpus(),
  if (reservedBytes > 0) _claimStack(reservedBytes),
  _dispatch(persistent, reserves: reservedBytes > 0),
  _serialBatch(),
  _submitBatch(resident, maximum, persistent, host),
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
  start.end = Jump(prepare.edge([table, count, base]));
  final [at, left, demand] = prepare.parameters;
  final job = prepare.read(at, 0);
  final size = _max(prepare, zero, prepare.read(job, _upper));
  final pieces = _max(
    prepare,
    one,
    prepare.add(UnsignedDivideI64(size, grain)),
  );
  prepare.write(job, _pieces, pieces);
  prepare.write(job, _result, zero);
  final requested = prepare.add(AddI64(demand, prepare.offset(pieces, -1)));
  final remaining = prepare.offset(left, -1);
  prepare.end = Branch(
    remaining,
    prepare.edge([prepare.offset(at, 8), remaining, requested]),
    check.edge(),
  );
  check.end = Branch(
    check.add(SignedLessI64(requested, check.number(2))),
    serial.edge(),
    query.edge(),
  );
  if (reserves) query.call(_stackClaim, []);
  final pool = persistent
      ? query.add(DataAddress(threadPool))
      : query.add(StackSpace(threadPoolBytes));
  final opened = persistent
      ? query.read(pool, _opened)
      : query.call(_open, [pool]);
  query.end = Branch(opened, launch.edge(), serial.edge());
  final ran = launch.call(_submit, [pool, table, count, requested]);
  if (!persistent) launch.call(closePool, [pool]);
  launch.end = Branch(ran, done.edge(), serial.edge());
  serial.end = Return(serial.call(_serial, [table, count]));
  done.end = Return(zero);
  return f.finish();
}

/// An exhausted stack is found here, where nothing is shared yet.
LirFunction _claimStack(int bytes) {
  final f = WordBuilder(_stackClaim), b = f.block(), zero = b.number(0);
  b.write(b.add(StackSpace(bytes)), 0, zero);
  b.end = Return(zero);
  return f.finish();
}

LirFunction _serialBatch() {
  final f = WordBuilder(_serial), start = f.block(2);
  final run = f.block(2), done = f.block();
  final zero = start.number(0), range = start.add(StackSpace(_recordSize));
  start.write(range, _first, zero);
  start.end = Jump(run.edge(start.parameters));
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
  run.end = Branch(left, run.edge([run.offset(at, 8), left]), done.edge());
  done.end = Return(zero);
  return f.finish();
}

ValueId minimum(WordBlock block, ValueId a, ValueId b) =>
    block.add(SelectI64(block.add(SignedLessI64(a, b)), a, b));

ValueId _max(WordBlock block, ValueId a, ValueId b) =>
    block.add(SelectI64(block.add(SignedLessI64(a, b)), b, a));

/// Choose a team under both the policy and the amount of useful work.
/// With concurrent submitters the busy pool stays with the current owner.
LirFunction _submitBatch(
  int resident,
  int? maximum,
  bool persistent,
  Host host,
) {
  final f = WordBuilder(_submit), start = f.block(4);
  final own = f.block(), serial = f.block();
  final [pool, table, count, requested] = start.parameters;
  final zero = start.number(0), one = start.number(1);
  final floor = start.number(resident);
  final demand = start.offset(requested, -1);
  final limit = maximum == null
      ? demand
      : minimum(start, demand, start.number(maximum));
  start.lock(pool);
  final unavailable = start.add(
    AddI64(start.read(pool, _closing), start.read(pool, _busy)),
  );
  start.end = Branch(unavailable, serial.edge(), own.edge());

  own.write(pool, _busy, one);
  final (size, available) = maximum == resident
      ? (own, floor)
      : persistent
      ? _sampleCapacity(f, own, pool, host)
      : (own, own.call(_capacity, []));
  final budget = maximum == resident ? floor : _max(size, floor, available);
  final target = minimum(size, budget, limit);
  // Retire under pressure. A smaller batch only needs fewer wakeups.
  if (resident != maximum) size.call(_trim, [pool, budget]);
  final live = size.call(_grow, [pool, target]);
  // A failed first creation leaves the entire interval with the caller.
  final publish = f.block(),
      check = f.block(),
      wait = f.block(),
      done = f.block();
  size.end = Branch(live, publish.edge(), done.edge());
  final helpers = minimum(publish, live, target);
  publish.write(pool, _permits, helpers);
  final width = publish.offset(helpers, 1);
  // Bound synchronization even for enormous loops. More slices than
  // participants let a faster thread take over work from a slower peer.
  publish.write(pool, _stripes, publish.add(MulI64(width, publish.number(4))));
  publish.write(pool, _batch, table);
  publish.write(pool, _unclaimed, count);
  publish.write(pool, _outstanding, zero);
  final caller = _publish(f, publish, pool, helpers, live, host);
  // The caller reserves the first slice before releasing the mutex.
  caller.call(_drain, [pool]);
  caller.end = Jump(check.edge());
  check.end = Branch(check.read(pool, _outstanding), wait.edge(), done.edge());
  wait.wait(pool, _done);
  wait.end = Jump(check.edge());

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
  publish.end = Branch(
    publish.add(EqualI64(helpers, live)),
    all.edge(),
    some.edge([helpers]),
  );
  all.wake(pool, _ready);
  all.end = Jump(caller.edge());
  some.call(wakeWaiter, [some.offset(pool, _ready)]);
  final left = some.offset(some.parameters.single, -1);
  some.end = Branch(left, some.edge([left]), caller.edge());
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
  start.end = Jump(claim.edge());

  final at = claim.read(pool, _batch), job = claim.read(at, 0);
  final end = claim.read(job, _upper);
  final parts = minimum(claim, stripes, claim.read(job, _pieces));
  final size = claim.add(UnsignedDivideI64(end, parts));
  final first = claim.add(SubI64(end, size));
  claim.write(range, _context, job);
  claim.write(range, _first, first);
  claim.write(range, _past, end);
  claim.write(job, _upper, first);
  final pieces = claim.offset(parts, -1);
  claim.write(job, _pieces, pieces);
  claim.end = Branch(pieces, run.edge(), advance.edge());
  advance.write(pool, _batch, advance.offset(at, 8));
  advance.write(
    pool,
    _unclaimed,
    advance.offset(advance.read(pool, _unclaimed), -1),
  );
  advance.end = Jump(run.edge());

  run.write(pool, _outstanding, run.offset(run.read(pool, _outstanding), 1));
  run.unlock(pool);
  final contribution = run.add(CallAddress(run.read(job, _action), [range]));
  run.lock(pool);
  run.write(
    job,
    _result,
    run.add(AddI64(run.read(job, _result), contribution)),
  );
  final left = run.offset(run.read(pool, _outstanding), -1);
  run.write(pool, _outstanding, left);
  run.end = Branch(run.read(pool, _unclaimed), claim.edge(), check.edge());
  check.end = Branch(left, exit.edge(), signal.edge());
  if (host == .linux) {
    signal.wake(pool, _done, limit: signal.number(1));
  } else {
    signal.call(wakeWaiter, [signal.offset(pool, _done)]);
  }
  signal.end = Jump(exit.edge());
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
