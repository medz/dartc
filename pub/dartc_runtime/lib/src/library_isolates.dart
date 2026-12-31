part of '../dartc_runtime.dart';

/// What gives a thread of the host its isolate, which it keeps, or the library
/// the only one of its host, which this makes under the lock of the library.
const openHost = Declaration(library: 'dartc:runtime', name: 'openHost');

/// Ends what a thread of the host has in the library. The system calls this
/// when such a thread ends, with its isolate.
const leaveHost = Declaration(library: 'dartc:runtime', name: 'leaveHost');

/// Waits for the workers that have begun to end, except for those that another
/// thread already waits for.
const reapWorkers = Declaration(library: 'dartc:runtime', name: 'reapWorkers');

const _detachThread = Declaration(library: 'libc', name: 'pthread_detach');
const _imageAt = Declaration(library: 'libc', name: 'dladdr');
final _leaveImage = windowsFunction('FreeLibraryAndExitThread');

// The words that the isolates of a library share after those that all programs have
// and the list of its allocations: the workers that nobody has waited for, how
// many of them have begun to end, the isolates of the host, whether the library
// is gone, the functions for C that isolates left, and one more than the key
// whose value holds the image.
const workersLeaving = 88, libraryHosts = 96, _isGone = 104;
const _imageKey = 120;

// What only an isolate of a library has after its heap: the next isolate of the
// host and the word that leads to this one.
const _nextHost = IsolateLayout.heapPlace + _held + 16;
const _hostPlace = _nextHost + 8;

/// How the isolates of a library live.
typedef LibraryIsolates = ({
  /// Whether each thread of the host has one of its own.
  bool isPerThread,

  /// Whether a loader maps the library alone, so that a worker can hold it.
  bool isShared,

  /// Whether the library can start workers, and whether it has a heap.
  bool startsWorkers,
  bool hasHeap,

  /// The lock of the library and its services.
  String mutex,
  Declaration lock,
  Declaration unlock,
  Declaration tryLock,

  /// Ends what an isolate of the host has open, and if it is the last one also
  /// what all of them share. Null if they open nothing.
  Declaration? cleanup,

  /// What the loader calls at the end of the image. Darwin has
  /// to be told of it.
  Declaration release,
});

extension on _IsolateThreads {
  LibraryIsolates get _library => library!;
  bool get _isWindows => layout.host == .windows;

  ValueId _shared(WordBlock b) => b.data(symbol(sharedWord));
  ValueId _key(WordBlock b, ValueId shared, [int at = 8]) =>
      b.offset(b.read(shared, at), -1);

  /// Takes the isolate off the list that its place is in.
  void _unlink(WordBuilder f, WordBlock b, ValueId block, WordBlock done) {
    final next = b.read(block, _nextHost), place = b.read(block, _hostPlace);
    final more = f.block();
    b
      ..write(place, 0, next)
      ..branch(next, more, done);
    more
      ..write(next, _hostPlace, place)
      ..jump(done);
  }

  LirFunction _openHost() {
    final f = WordBuilder(openHost), b = f.block();
    final gone = f.block(), live = f.block(), first = f.block();
    final open = f.block(), link = f.block(), more = f.block();
    final done = f.block();
    final shared = _shared(b), lock = b.data(_library.mutex);
    if (_library.isPerThread) b.call(_library.lock, [lock]);
    b.branch(b.read(shared, _isGone), gone, live);
    gone.end = Return(gone.call(abortProcess, []));
    live.branch(live.read(shared, 8), open, first);
    _prepare(f, first, shared, gone, open);
    final block = open.call(openIsolate, [open.number(0)]);
    open.branch(block, link, gone);
    final hosts = link.offset(shared, libraryHosts);
    final next = link.read(hosts, 0);
    link
      ..write(block, _nextHost, next)
      ..write(block, _hostPlace, hosts)
      ..write(hosts, 0, block)
      ..branch(next, more, done);
    more
      ..write(next, _hostPlace, more.offset(block, _nextHost))
      ..jump(done);
    if (_library.isPerThread) {
      final kept = f.block(), key = _key(done, shared);
      done.branch(done.status(setThreadValue, [key, block]), gone, kept);
      kept
        ..call(_library.unlock, [lock])
        ..end = Return(block);
    } else {
      done.end = Return(block);
    }
    return f.finish();
  }

  /// Makes what the first isolate needs: the keys, and what tells the end of
  /// the process from that of the image.
  void _prepare(
    WordBuilder f,
    WordBlock first,
    ValueId shared,
    WordBlock fail,
    WordBlock done,
  ) {
    var b = first;
    final place = b.add(StackSpace(8));
    void key(int at, ValueId ended) {
      final next = f.block();
      b.write(place, 0, b.number(0));
      b.branch(b.status(makeThreadKey, [place, ended]), fail, next);
      b = next;
      b.write(shared, at, b.offset(b.read(place, 0), 1));
    }

    if (layout.host == .darwin) {
      final next = f.block();
      final release = b.data(symbol(_library.release));
      b.branch(b.status(releaseAtUnload, [release]), fail, next);
      b = next;
    }
    if (!_isWindows) {
      b.call(watchProcess, []);
      if (_library.isShared && _library.startsWorkers) {
        // The system calls it when the worker has left the code here.
        key(_imageKey, b.data(closeLibrary.name));
      }
    }
    key(8, _library.isPerThread ? b.data(symbol(leaveHost)) : b.number(0));
    b.jump(done);
  }

  LirFunction _leaveHost() {
    final f = WordBuilder(leaveHost), entry = f.block(1);
    final block = entry.parameters.single, shared = _shared(entry);
    final live = f.block(), idle = f.block(), done = f.block();
    final unlinked = f.block();
    done.end = Return(done.number(0));
    var gone = entry.read(shared, _isGone);
    // Then the others are gone, and with them whoever had a lock.
    if (_isWindows) {
      gone = entry.either(gone, _isEnding(entry));
    }
    entry.branch(gone, done, live);
    // Frames of Dart are left if C ended the thread in a callback.
    live.branch(live.read(block, layout.offsets[suspendedFrames]!), done, idle);
    final key = _key(idle, shared), lock = idle.data(_library.mutex);
    idle.call(setThreadValue, [key, block]);
    final outer = idle.add(SwapIsolate(block));
    _end(idle, last: idle.number(0));
    idle.call(_library.lock, [lock]);
    _unlink(f, idle, block, unlinked);
    unlinked
      ..call(_library.unlock, [lock])
      ..call(closeIsolate, [])
      ..call(setThreadValue, [key, unlinked.number(0)])
      ..add(SwapIsolate(outer));
    // Windows can hold a lock here that a thread needs to end.
    if (_library.startsWorkers && !_isWindows) unlinked.call(reapWorkers, []);
    unlinked.jump(done);
    return f.finish();
  }

  /// Runs what is left to do in the isolate of the host that runs.
  void _end(WordBlock b, {required ValueId last}) {
    if (_library.cleanup case final cleanup?) b.call(cleanup, [last]);
    if (resources) b.call(closeResourcesAtExit, []);
  }

  /// Adds [record] to the workers, and goes on in [next].
  void _push(
    WordBuilder f,
    WordBlock b,
    ValueId shared,
    ValueId record,
    WordBlock next, [
    List<ValueId>? args,
  ]) {
    final swap = f.block();
    b.jump(swap);
    final place = swap.offset(shared, sharedWorkers),
        first = swap.read(place, 0);
    swap.write(record, workerNext, first);
    swap.fork(
      swap.equal(swap.call(compareExchange, [place, first, record]), first),
      next.edge(args),
      swap.edge(),
    );
  }

  /// Takes the whole list, so that each record has one who waits for it.
  LirFunction _reapWorkers() {
    final f = WordBuilder(reapWorkers), b = f.block(), check = f.block();
    final take = f.block(), look = f.block(1), one = f.block();
    final join = f.block(), keep = f.block(), count = f.block();
    final done = f.block(), fail = f.block();
    done.end = Return(done.number(0));
    fail.end = Return(fail.call(abortProcess, []));
    final shared = _shared(b), zero = b.number(0);
    b.jump(check);
    final place = check.offset(shared, sharedWorkers);
    final first = check.read(place, 0);
    check.branch(check.read(shared, workersLeaving), take, done);
    take.fork(
      take.equal(take.call(compareExchange, [place, first, zero]), first),
      look.edge([first]),
      check.edge(),
    );
    final record = look.parameters.single;
    look.branch(record, one, done);
    final next = one.read(record, workerNext);
    one.branch(
      one.add(AcquireWord(one.offset(record, workerLeaving))),
      join,
      keep,
    );
    _push(f, keep, shared, record, look, [next]);
    final joined = f.block();
    join.branch(
      join.status(joinThread, [join.read(record, 0), zero]),
      fail,
      joined,
    );
    joined
      ..call(nativeFree, [record])
      ..jump(count);
    final leaving = count.offset(shared, workersLeaving);
    final before = count.read(leaving, 0);
    final found = count.call(compareExchange, [
      leaving,
      before,
      count.offset(before, -1),
    ]);
    count.fork(count.equal(found, before), look.edge([next]), count.edge());
    return f.finish();
  }

  /// Nobody calls the library any more if its image goes. The process can end
  /// while others do, and then all stays as it is.
  LirFunction _closeLibrary(Declaration id) {
    final isWindows = _isWindows, isShared = _library.isShared;
    final f = WordBuilder(id);
    final b = f.block(endParameters(isWindows: isWindows, isShared: isShared));
    final done = f.block(), unlock = f.block(), begin = f.block();
    done.end = Return(done.number(0));
    final shared = _shared(b), lock = b.data(_library.mutex);
    unlock
      ..call(_library.unlock, [lock])
      ..jump(done);
    final goes = ifUnloaded(
      f,
      b,
      done,
      isWindows: isWindows,
      isShared: isShared,
      own: _library.mutex,
    );
    final lives = f.block();
    goes.branch(goes.read(shared, 8), lives, done);
    lives.branch(lives.status(_library.tryLock, [lock]), done, begin);
    final close = _ifIdle(f, begin, shared, unlock);
    close.write(shared, _isGone, close.number(1));
    final hosts = _forgetWorkers(f, close, shared);

    // What they share ends with the last one, so there must be one.
    final outer = hosts.add(SwapIsolate(hosts.number(0)));
    final each = f.block(1), spare = f.block();
    final known = hosts.read(shared, libraryHosts), made = f.block();
    hosts.fork(known, each.edge([known]), made.edge());
    final fresh = made.call(openIsolate, [made.number(0)]);
    made
      ..write(fresh, _nextHost, made.number(0))
      ..jump(each, [fresh]);
    final block = each.parameters.single;
    final after = each.read(block, _nextHost);
    each.add(SwapIsolate(block));
    _end(each, last: each.equal(after, each.number(0)));
    _drop(each, block);
    each.fork(after, each.edge([after]), spare.edge());
    final ends = f.block(), clean = f.block();
    final kept = spare.read(shared, spareBlock);
    spare.branch(kept, clean, ends);
    clean.add(SwapIsolate(kept));
    _drop(clean, kept);
    clean.jump(ends);
    ends.add(SwapIsolate(outer));
    ends.call(deleteThreadKey, [_key(ends, shared)]);
    if (_library.isShared && _library.startsWorkers && !_isWindows) {
      ends.call(deleteThreadKey, [_key(ends, shared, _imageKey)]);
    }
    ends
      ..write(shared, 8, ends.number(0))
      ..write(shared, libraryHosts, ends.number(0))
      ..jump(unlock);
    return f.finish();
  }

  /// Goes to [busy] if a call waits for C or a worker runs, which keeps all.
  WordBlock _ifIdle(
    WordBuilder f,
    WordBlock b,
    ValueId shared,
    WordBlock busy,
  ) {
    final host = f.block(1), hosted = f.block();
    final worker = f.block(1), working = f.block(), next = f.block();
    b.jump(host, [b.read(shared, libraryHosts)]);
    final at = host.parameters.single;
    host.fork(
      at,
      hosted.edge(),
      worker.edge([host.read(shared, sharedWorkers)]),
    );
    hosted.fork(
      hosted.read(at, layout.offsets[suspendedFrames]!),
      busy.edge(),
      host.edge([hosted.read(at, _nextHost)]),
    );
    final record = worker.parameters.single;
    worker.branch(record, working, next);
    working.fork(
      working.add(AcquireWord(working.offset(record, workerLeaving))),
      worker.edge([working.read(record, workerNext)]),
      busy.edge(),
    );
    return next;
  }

  WordBlock _forgetWorkers(WordBuilder f, WordBlock b, ValueId shared) {
    final each = f.block(1), forget = f.block(), next = f.block();
    b.jump(each, [b.read(shared, sharedWorkers)]);
    final record = each.parameters.single;
    each.branch(record, forget, next);
    final thread = forget.read(record, 0);
    final after = forget.read(record, workerNext);
    if (_isWindows) {
      forget.call(windowsCloseHandle, [thread]);
    } else if (_library.isShared) {
      // It has left the image, but can be the one that runs this.
      forget.call(_detachThread, [thread]);
    } else {
      forget.call(joinThread, [thread, forget.number(0)]);
    }
    forget
      ..call(nativeFree, [record])
      ..jump(each, [after]);
    return next;
  }

  /// Unmaps all of the isolate that runs, which has the [block].
  void _drop(WordBlock b, ValueId block) {
    final memory = b.read(block, isolateMapping);
    b
      ..call(dropHeap, [])
      ..call(unmapPages, [memory, b.number(2 * layout.bytes)]);
  }

  /// What the thread of a worker does before its code runs, and at its end.
  void _enterWorker(WordBlock b, ValueId block) {
    final shared = _shared(b);
    b.call(setThreadValue, [_key(b, shared), block]);
    if (_library.isShared && !_isWindows) {
      final image = b.read(b.read(block, isolateRecord), workerImage);
      b.call(setThreadValue, [_key(b, shared, _imageKey), image]);
    }
  }
}
