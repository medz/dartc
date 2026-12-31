part of 'runtime.dart';

/// The threads that run the parts of loops, and how they share those.

/// What waits for a condition of the pool or for its lock. The functions of C
/// give an error, or zero.
external int startMutex(int mutex, int attributes);
external int endMutex(int mutex);
external void lockMutex(int mutex);
external void unlockMutex(int mutex);
external int startCondition(int condition, int attributes);
external int endCondition(int condition);
external void waitCondition(int condition, int mutex);
external void wakeAllWaiters(int condition);
external void wakeWaiter(int condition);

/// Wakes at most [count] on Linux.
external void notifyWaiters(int condition, int count);

/// A thread of Linux begins with its node at the end of its stack.
external int mapWorker();
external void unmapWorker(int node);
external int startWorker(int code, int node);
external int joinWorker(int node);

external int nativeAllocate(int bytes);
external void nativeFree(int address);
external int createThread(int handle, int attributes, int code, int argument);
external int joinThread(int thread, int result);
external Never abortProcess();
external int clockTime(int clock, int sample);

/// How many threads besides the one that asks can run now.
external int capacity();

/// The address of [worker], and that of the pool of a command.
external int workerCode();
external int threadPool();

/// The error of a function of C, which has 32 bits.
int _status(int result) => result & 0xffffffff;

/// Whether the pool is that of a process, not of one call of a library.
const _persists = bool.fromEnvironment('pool.persists');

/// Whether an exhausted stack ends only its isolate.
const _hasIsolates = bool.fromEnvironment('pool.isolates');

/// Whether the program has no library of C and asks the kernel.
bool get _isKernel => !isDarwin && !isWindows;

/// Fails where the stack has no room for a task and what calls that.
external void claimStack();

/// A start of a thread that takes longer is the last one for this batch.
const _slowStart = 250 * 1000;

/// A process owns one pool. A C caller lends its pool only until it returns.
/// The lock at the base protects all fields, also when workers leave.
extension type const _Pool(int _at) {
  int get ready => _at + poolReady;
  int get done => _at + poolDone;

  int get isOpen => loadInt64(_at + poolOpened);
  set isOpen(int to) => store64(_at + poolOpened, to);
  int get isClosing => loadInt64(_at + poolClosing);
  set isClosing(int to) => store64(_at + poolClosing, to);
  int get isBusy => loadInt64(_at + poolBusy);
  set isBusy(int to) => store64(_at + poolBusy, to);

  /// Workers that can be joined, the last created first, and their number.
  int get head => loadInt64(_at + poolHead);
  set head(int node) => store64(_at + poolHead, node);
  int get live => loadInt64(_at + poolLive);
  set live(int count) => store64(_at + poolLive, count);

  /// The table of the jobs that are left, how many those are, the slices that
  /// run now, and how many slices to make of a job.
  int get batch => loadInt64(_at + poolBatch);
  set batch(int table) => store64(_at + poolBatch, table);
  int get unclaimed => loadInt64(_at + poolUnclaimed);
  set unclaimed(int count) => store64(_at + poolUnclaimed, count);
  int get outstanding => loadInt64(_at + poolOutstanding);
  set outstanding(int count) => store64(_at + poolOutstanding, count);
  int get stripes => loadInt64(_at + poolStripes);
  set stripes(int count) => store64(_at + poolStripes, count);

  /// How many workers may still take part in the batch.
  int get permits => loadInt64(_at + poolPermits);
  set permits(int count) => store64(_at + poolPermits, count);

  /// What [capacity] gave, and until when that holds.
  int get nextSample => loadInt64(_at + poolNextSample);
  set nextSample(int time) => store64(_at + poolNextSample, time);
  int get available => loadInt64(_at + poolAvailable);
  set available(int count) => store64(_at + poolAvailable, count);
}

/// What a thread of the pool knows of itself.
extension type const _Worker(int _at) {
  int get owner => loadInt64(_at);
  set owner(int pool) => store64(_at, pool);
  int get link => loadInt64(_at + 8);
  set link(int node) => store64(_at + 8, node);
  int get handle => _at + workerPlace;
  int get isRetired => loadInt64(_at + 24);
  set isRetired(int to) => store64(_at + 24, to);
}

/// What a loop leaves to threads: the code for a range of it, the sum of what
/// that gave, the upper limit of what is left and in how many slices.
extension type const _Job(int _at) {
  int get action => loadInt64(_at);
  int get result => loadInt64(_at + jobResult);
  set result(int value) => store64(_at + jobResult, value);
  int get upper => loadInt64(_at + jobUpper);
  set upper(int limit) => store64(_at + jobUpper, limit);
  int get pieces => loadInt64(_at + jobPieces);
  set pieces(int count) => store64(_at + jobPieces, count);

  /// Runs what [range] says of this.
  int run(_Range range) => callWith(action, range._at);
}

/// The part of a job from [first] to [past], in the frame of who runs it.
extension type const _Range(int _at) {
  set job(_Job job) => store64(_at, job._at);
  set first(int index) => store64(_at + rangeFirst, index);
  set past(int index) => store64(_at + rangePast, index);
}

/// The time by a clock that only goes on.
int nanoseconds() {
  final sample = stackWords(2);
  store64(sample, 0);
  store64(sample + 8, 0);
  clockTime(isDarwin ? 6 : 1, sample);
  return loadInt64(sample) * 1000000000 + loadInt64(sample + 8);
}

/// Sizes each of the [count] jobs in [table] by complete grains of work. An
/// ordinary call is one item that has no parts. The [demand] at first leaves
/// out calls below the cutoff.
int runRanges(int table, int count, int demand, int grain) {
  var at = table, left = count, requested = demand;
  do {
    final job = _Job(loadInt64(at)), upper = job.upper;
    final whole = quotient(upper < 0 ? 0 : upper, grain);
    final pieces = whole < 1 ? 1 : whole;
    job
      ..pieces = pieces
      ..result = 0;
    requested += pieces - 1;
    at += 8;
    left--;
  } while (left != 0);
  if (requested >= 2) {
    // An exhausted stack is found here, where nothing is shared yet.
    if (_hasIsolates) claimStack();
    final pool = _persists ? threadPool() : stackWords(poolWords);
    if ((_persists ? _Pool(pool).isOpen : openPool(pool)) != 0) {
      final ran = submit(pool, table, count, requested);
      if (!_persists) closePool(pool);
      if (ran != 0) return 0;
    }
  }
  final range = _Range(stackWords(3))..first = 0;
  at = table;
  left = count;
  do {
    final job = _Job(loadInt64(at));
    range
      ..job = job
      ..past = job.upper;
    job.result = job.run(range);
    at += 8;
    left--;
  } while (left != 0);
  return 0;
}

/// Chooses a team by the policy and the amount of useful work, and runs the
/// jobs in [table] with it. Gives zero if it left them. When several isolates
/// ask at once, the busy pool stays with who has it.
int submit(int at, int table, int count, int requested) {
  final pool = _Pool(at), demand = requested - 1;
  lockMutex(at);
  if (pool.isClosing + pool.isBusy != 0) {
    unlockMutex(at);
    return 0;
  }
  pool.isBusy = 1;
  // Work changes every batch. The load changes over seconds, and even asking
  // for the processors can open a file on Linux.
  final int budget;
  if (_persists) {
    final now = nanoseconds();
    if (now >= pool.nextSample) {
      pool.available = capacity();
      pool.nextSample = now + 1000000000;
    }
    budget = pool.available;
  } else {
    budget = capacity();
  }
  final target = budget < demand ? budget : demand;
  // Retire under pressure. A smaller batch only needs fewer wakeups.
  trimPool(at, budget);
  final live = growPool(at, target);
  if (live != 0) {
    final helpers = live < target ? live : target;
    pool
      ..permits = helpers
      // Bound synchronization even for enormous loops. More slices than
      // participants let a faster thread take over work from a slower peer.
      ..stripes = (helpers + 1) * 4
      ..batch = table
      ..unclaimed = count
      ..outstanding = 0;
    if (_isKernel) {
      notifyWaiters(pool.ready, helpers);
    } else if (helpers == live) {
      wakeAllWaiters(pool.ready);
    } else {
      var left = helpers;
      do {
        wakeWaiter(pool.ready);
        left--;
      } while (left != 0);
    }
    // This takes the first slice before it gives up the lock.
    drain(at);
    while (pool.outstanding != 0) {
      waitCondition(pool.done, at);
    }
  }
  pool
    ..batch = 0
    ..isBusy = 0;
  unlockMutex(at);
  return live;
}

/// Takes slices from the end of the jobs, under the lock, until none is left.
/// The quotient leaves at least one item for each slice that remains, and the
/// last one takes all, also of a job without parts.
void drain(int at) {
  final pool = _Pool(at), stripes = pool.stripes;
  final range = _Range(stackWords(3));
  int left;
  do {
    final table = pool.batch, job = _Job(loadInt64(table));
    final end = job.upper, pieces = job.pieces;
    final parts = stripes < pieces ? stripes : pieces;
    final first = end - quotient(end, parts), rest = parts - 1;
    range
      ..job = job
      ..first = first
      ..past = end;
    job
      ..upper = first
      ..pieces = rest;
    if (rest == 0) {
      pool.batch = table + 8;
      pool.unclaimed -= 1;
    }
    pool.outstanding += 1;
    unlockMutex(at);
    final part = job.run(range);
    lockMutex(at);
    job.result += part;
    left = pool.outstanding - 1;
    pool.outstanding = left;
  } while (pool.unclaimed != 0);
  if (left == 0) {
    if (_isKernel) {
      notifyWaiters(pool.done, 1);
    } else {
      wakeWaiter(pool.done);
    }
  }
}

/// What a thread of the pool runs. Between batches it keeps no reference to
/// memory of a caller.
int worker(int at) {
  final node = _Worker(at), pool = _Pool(node.owner);
  lockMutex(pool._at);
  while (node.isRetired == 0) {
    if (pool.unclaimed != 0) {
      final permits = pool.permits;
      if (permits != 0) {
        pool.permits = permits - 1;
        drain(pool._at);
        continue;
      }
    }
    waitCondition(pool.ready, pool._at);
  }
  unlockMutex(pool._at);
  return 0;
}

/// Gives whether the pool at [at] can be used.
int openPool(int at) {
  final pool = _Pool(at);
  if (isDarwin) {
    pool.isOpen = 0;
    if (_status(startMutex(at, 0)) != 0) return 0;
    if (_status(startCondition(pool.ready, 0)) != 0) {
      endMutex(at);
      return 0;
    }
    if (_status(startCondition(pool.done, 0)) != 0) {
      endCondition(pool.ready);
      endMutex(at);
      return 0;
    }
  } else {
    // An unlocked lock and two empty lists of who waits own nothing.
    store64(at, 0);
    store64(pool.ready, 0);
    store64(pool.done, 0);
  }
  pool
    ..isClosing = 0
    ..isBusy = 0
    ..head = 0
    ..live = 0
    ..unclaimed = 0
    ..isOpen = 1;
  return 1;
}

/// Joins idle workers. The end of a process must not wait for work of another
/// isolate. A call of C that returns always owns its pool.
void closePool(int at) {
  final pool = _Pool(at);
  if (pool.isOpen == 0) return;
  lockMutex(at);
  pool.isClosing = 1;
  if (pool.isBusy == 0) trimPool(at, 0);
  unlockMutex(at);
  // Others can use the lock of a process until that ends.
  if (!_persists && isDarwin) {
    endCondition(pool.done);
    endCondition(pool.ready);
    endMutex(at);
  }
}

/// Starts workers up to [target] while that is fast, and gives how many there
/// are. If a start fails, the owner of the pool still has all the work.
int growPool(int at, int target) {
  final pool = _Pool(at);
  var live = pool.live;
  while (live < target) {
    final place = _isKernel ? mapWorker() : nativeAllocate(workerBytes);
    if (place == 0) break;
    final node = _Worker(place)
      ..owner = at
      ..link = pool.head
      ..isRetired = 0;
    final before = nanoseconds();
    final error = _isKernel
        ? startWorker(workerCode(), place)
        : createThread(node.handle, 0, workerCode(), place);
    if (_status(error) != 0) {
      if (_isKernel) {
        unmapWorker(place);
      } else {
        nativeFree(place);
      }
      break;
    }
    live++;
    pool
      ..head = place
      ..live = live;
    if (before + _slowStart < nanoseconds()) break;
  }
  return live;
}

/// Lets the workers above [keep] go. It marks them under the lock and joins
/// them without it. Only who has the pool can do that, while no slice runs.
void trimPool(int at, int keep) {
  final pool = _Pool(at), live = pool.live;
  if (keep >= live) return;
  final head = pool.head;
  var node = head, count = live;
  do {
    _Worker(node).isRetired = 1;
    node = _Worker(node).link;
    count--;
  } while (keep < count);
  pool
    ..head = node
    ..live = count;
  if (_isKernel) {
    notifyWaiters(pool.ready, live);
  } else {
    wakeAllWaiters(pool.ready);
  }
  unlockMutex(at);
  var leaving = head;
  do {
    final error = _isKernel
        ? joinWorker(leaving)
        : joinThread(loadInt64(_Worker(leaving).handle), 0);
    if (_status(error) != 0) abortProcess();
    final next = _Worker(leaving).link;
    if (_isKernel) {
      unmapWorker(leaving);
    } else {
      nativeFree(leaving);
    }
    leaving = next;
  } while (leaving != node);
  lockMutex(at);
}
