part of '../dartc_runtime.dart';

/// What gives a thread of the host its isolate, which it keeps, or the library
/// the only one of its host, which this makes under the lock of the library.
const openHost = Declaration(library: 'dartc:runtime', name: 'openHost');

/// Ends what a thread of the host has in the library. The system calls this
/// when such a thread ends, with its isolate.
const leaveHost = Declaration(library: 'dartc:runtime', name: 'leaveHost');

/// Waits for the workers that have begun to end, so that none is in the library
/// once the host knows of its end.
const reapWorkers = Declaration(library: 'dartc:runtime', name: 'reapWorkers');

/// What the end of the process calls with a word, in which it leaves a number
/// that is not zero. It is a function of C, which outlasts the library.
const processEndHandler = 'time';

const _detachThread = Declaration(library: 'libc', name: 'pthread_detach');
const _imageAt = Declaration(library: 'libc', name: 'dladdr');
final _imageWith = windowsFunction('GetModuleHandleExW');
final _leaveImage = windowsFunction('FreeLibraryAndExitThread');
final _isShuttingDown = windowsFunction('RtlDllShutdownInProgress');

// The words that the isolates of a library share after those that all programs have
// and the list of its allocations: the workers that nobody has waited for, how
// many of them have begun to end, the isolates of the host, whether the library
// is gone, the word that is not zero once the process ends, and one more than
// the key whose value holds the image.
const _workers = 80, workersLeaving = 88, libraryHosts = 96, _isGone = 104;
const _processEnds = 112, _imageKey = 120;

// What an isolate of a library has after the words of all: the record of its
// worker, the next isolate of the host and the word that leads to this one.
const _record = 64, _nextHost = 72, _hostPlace = 80;

/// A record of a worker has its thread, whether it has begun to end, the next
/// one, and the image that it holds. The library sets the second.
const _isLeaving = 8, _nextRecord = 16, _image = 24, _recordBytes = 32;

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

  /// What the loader calls at the end of the image, by its symbol. Darwin has
  /// to be told of it.
  String release,
});

extension on _IsolateThreads {
  LibraryIsolates get _library => library!;
  bool get _isWindows => layout.host == .windows;

  ValueId _shared(WordBlock b) => b.data(symbol(sharedWord));
  ValueId _key(WordBlock b, ValueId shared, [int at = 8]) =>
      b.offset(b.read(shared, at), -1);

  /// Whether Windows ends the process. All other threads are gone then. The
  /// answer is one byte.
  ValueId _isEnding(WordBlock b) =>
      b.add(AndI64(b.call(_isShuttingDown, []), b.number(0xff)));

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
      done
        ..call(setThreadValue, [_key(done, shared), block])
        ..call(_library.unlock, [lock]);
    }
    done.end = Return(block);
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
      final release = b.data(_library.release);
      b.branch(b.status(releaseAtUnload, [release]), fail, next);
      b = next;
    }
    if (!_isWindows) {
      // Without the handle of an image, the handler only runs at the end of the
      // process. What it calls must last longer than the image.
      final next = f.block();
      final word = b.call(nativeAllocate, [b.number(8)]);
      b.branch(word, next, fail);
      b = next;
      b.write(word, 0, b.number(0));
      final ValueId handler;
      if (_library.isShared) {
        final name = b.add(StackSpace(8));
        b.write(name, 0, b.number(0x656d6974)); // "time"
        final any = b.number(layout.host == .darwin ? -2 : 0);
        handler = b.call(findSymbol, [any, name]);
        final found = f.block();
        b.branch(handler, found, fail);
        b = found;
      } else {
        handler = b.data(processEndHandler);
      }
      final kept = f.block();
      b.branch(
        b.status(onProcessExit, [handler, word, b.number(0)]),
        fail,
        kept,
      );
      b = kept;
      b.write(shared, _processEnds, word);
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
    if (_library.startsWorkers) unlinked.call(reapWorkers, []);
    unlinked.jump(done);
    return f.finish();
  }

  /// Runs what is left to do in the isolate of the host that runs.
  void _end(WordBlock b, {required ValueId last}) {
    if (_library.cleanup case final cleanup?) b.call(cleanup, [last]);
    if (resources) b.call(closeResourcesAtExit, []);
  }

  /// Gives the end of `open` a record of the worker, which holds the image, in the block
  /// that this returns.
  (WordBlock, ValueId) _holdImage(
    WordBuilder f,
    WordBlock open,
    WordBlock release,
  ) {
    var b = f.block();
    final record = open.call(nativeAllocate, [open.number(_recordBytes)]);
    open.branch(record, b, release);
    b.write(record, _isLeaving, b.number(0));
    if (!_library.isShared) return (b, record);
    final fail = _forget(f, record, release), held = f.block();
    final own = b.data(symbol(_isolateMain));
    if (_isWindows) {
      final flags = b.number(4); // GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS
      final place = b.offset(record, _image);
      b.branch(b.status(_imageWith, [flags, own, place]), held, fail);
      return (held, record);
    }
    final info = b.add(StackSpace(32)), found = f.block();
    b.branch(b.status(_imageAt, [own, info]), found, fail);
    // RTLD_NOW and RTLD_NOLOAD.
    final mode = found.number(layout.host == .darwin ? 0x12 : 6);
    final image = found.call(openLibrary, [found.read(info, 0), mode]);
    found
      ..write(record, _image, image)
      ..branch(image, held, fail);
    return (held, record);
  }

  WordBlock _forget(WordBuilder f, ValueId record, WordBlock next) => f.block()
    ..call(nativeFree, [record])
    ..jump(next);

  void _startWorker(
    WordBuilder f,
    WordBlock open,
    ValueId block,
    WordBlock release,
    WordBlock done,
  ) {
    final (b, record) = _holdImage(f, open, release);
    final fail = f.block(), add = f.block();
    b.write(block, _record, record);
    _isWindows
        ? _createWindows(b, block, fail, add, record)
        : _createHost(b, block, fail, add, record);
    if (_library.isShared) {
      fail.call(closeLibrary, [fail.read(record, _image)]);
    }
    fail
      ..call(nativeFree, [record])
      ..jump(release);
    final added = f.block();
    _push(f, add, _shared(add), record, added);
    added
      ..call(reapWorkers, [])
      ..jump(done);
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
    final place = swap.offset(shared, _workers), first = swap.read(place, 0);
    swap.write(record, _nextRecord, first);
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
    final place = check.offset(shared, _workers);
    final first = check.read(place, 0);
    check.branch(check.read(shared, workersLeaving), take, done);
    take.fork(
      take.equal(take.call(compareExchange, [place, first, zero]), first),
      look.edge([first]),
      check.edge(),
    );
    final record = look.parameters.single;
    look.branch(record, one, done);
    final next = one.read(record, _nextRecord);
    one.branch(
      one.add(AcquireWord(one.offset(record, _isLeaving))),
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
    final given = _isWindows && _library.isShared;
    final f = WordBuilder(id), b = f.block(given ? 3 : 0);
    final done = f.block(), unlock = f.block(), begin = f.block();
    done.end = Return(done.number(0));
    final shared = _shared(b), lock = b.data(_library.mutex);
    unlock
      ..call(_library.unlock, [lock])
      ..jump(done);
    final lives = _ifUnloaded(f, b, shared, done);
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
    final kept = spare.read(shared, _spareBlock);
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

  /// Goes to [done] if nobody has called the library or the process ends.
  WordBlock _ifUnloaded(
    WordBuilder f,
    WordBlock b,
    ValueId shared,
    WordBlock done,
  ) {
    final used = f.block(), next = f.block();
    if (_isWindows && _library.isShared) {
      // The last argument of DllMain tells why the image goes.
      b.branch(b.parameters.last, done, used);
      used.branch(used.read(shared, 8), next, done);
      return next;
    }
    b.branch(b.read(shared, 8), used, done);
    if (!_isWindows) {
      used.branch(used.read(used.read(shared, _processEnds), 0), done, next);
      return next;
    }
    // An executable stays, so that this is the end of the process.
    final other = f.block(), own = used.data(_library.mutex);
    final image = used.add(StackSpace(8)), first = used.add(StackSpace(8));
    // Neither adds a reference.
    used
      ..call(_imageWith, [used.number(6), own, image])
      ..call(_imageWith, [used.number(2), used.number(0), first]);
    final isFirst = used.equal(used.read(image, 0), used.read(first, 0));
    used.branch(isFirst, done, other);
    other.branch(_isEnding(other), done, next);
    return next;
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
    host.fork(at, hosted.edge(), worker.edge([host.read(shared, _workers)]));
    hosted.fork(
      hosted.read(at, layout.offsets[suspendedFrames]!),
      busy.edge(),
      host.edge([hosted.read(at, _nextHost)]),
    );
    final record = worker.parameters.single;
    worker.branch(record, working, next);
    working.fork(
      working.add(AcquireWord(working.offset(record, _isLeaving))),
      worker.edge([working.read(record, _nextRecord)]),
      busy.edge(),
    );
    return next;
  }

  WordBlock _forgetWorkers(WordBuilder f, WordBlock b, ValueId shared) {
    final each = f.block(1), forget = f.block(), next = f.block();
    b.jump(each, [b.read(shared, _workers)]);
    final record = each.parameters.single;
    each.branch(record, forget, next);
    final thread = forget.read(record, 0);
    final after = forget.read(record, _nextRecord);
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
    final memory = b.read(block, _mapping);
    if (hasHeap) b.call(dropHeap, []);
    b.call(unmapPages, [memory, b.number(2 * layout.bytes)]);
  }

  /// What the thread of a worker does before its code runs, and at its end.
  void _enterWorker(WordBlock b, ValueId block) {
    final shared = _shared(b);
    b.call(setThreadValue, [_key(b, shared), block]);
    if (_library.isShared && !_isWindows) {
      final image = b.read(b.read(block, _record), _image);
      b.call(setThreadValue, [_key(b, shared, _imageKey), image]);
    }
  }

  void _leaveWorker(WordBlock b, ValueId block) {
    final zero = b.number(0), record = b.read(block, _record);
    final image = b.read(record, _image);
    b
      ..call(setThreadValue, [_key(b, _shared(b)), zero])
      ..call(closeIsolate, [])
      ..end = Return(
        _isWindows
            ? _library.isShared
                  ? b.call(_leaveImage, [image, zero])
                  : b.call(windowsExitThread, [zero])
            : b.call(_leaveThread, [zero]),
      );
  }
}
