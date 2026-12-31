part of 'runtime.dart';

/// How a library gives isolates to the threads of its host, and how it ends.

/// The locks of a library, which can count the entries of a thread.
external void lockLibrary(int lock);
external void unlockLibrary(int lock);

/// Zero if the thread has the lock now.
external int tryLibrary(int lock);

external int createKey(int place, int ended);
external int keepThreadValue(int key, int value);
external int deleteThreadKey(int key);
external int detachThread(int thread);

/// Tells Darwin what to call when the image goes.
external int releaseAtUnload(int code);

/// Has the library know the end of the process.
external void watchProcess();

/// Has this thread go on in the isolate at [block], and gives that before it.
/// No address of the block of this isolate is good in a function that calls it.
external int swapIsolate(int block);

/// What a library calls only if there is something to do. The first ends what an
/// isolate of the host has open, and what all share if it is the [last] one. The
/// others are [closeResources] of its objects, [reapWorkers] and [newKey].
external void endAssets(int last);
external void closeResources();
external void reapStarted();
external void keepImageKey(int place, int ended);

/// The functions of Windows by their names, so that a host need not link ntdll.
external int moduleOf(int name);
external int functionOf(int module, int name);

/// The addresses of the lock, and of what a thread of the host, the image and
/// the thread of a worker call at their ends.
external int libraryLock();
external int hostEnd();
external int libraryEnd();
external int imageEnd();

/// The address of a word that leads to one that is not zero once the process
/// ends.
external int processEnding();

/// The next isolate of the host, and the word that leads to this one.
const _nextPlace = _heldPlace + 16, _linkPlace = _nextPlace + 8;

/// An isolate of the library that is the only one of its host. The caller has
/// the lock.
int openHost() => _linkHost(0);

/// An isolate for this thread of the host, which it keeps.
int openThreadHost() {
  final lock = libraryLock();
  lockLibrary(lock);
  final at = _linkHost(hostEnd());
  final key = loadInt64(sharedWord() + sharedKey) - 1;
  if (_status(keepThreadValue(key, at)) != 0) abortProcess();
  unlockLibrary(lock);
  return at;
}

/// Adds a new isolate to those of the host. The first one makes the key, for
/// whose values the system calls [ended].
int _linkHost(int ended) {
  final shared = sharedWord();
  if (loadInt64(shared + sharedGone) != 0) abortProcess();
  if (loadInt64(shared + sharedKey) == 0) {
    if (isDarwin && _status(releaseAtUnload(libraryEnd())) != 0) abortProcess();
    if (!isWindows) watchProcess();
    // This lets go of the image when a worker has left the code here.
    keepImageKey(shared + sharedImageKey, imageEnd());
    newKey(shared + sharedKey, ended);
  }
  final at = openIsolate(0);
  if (at == 0) abortProcess();
  final hosts = shared + libraryHosts, next = loadInt64(hosts);
  store64(at + _nextPlace, next);
  store64(at + _linkPlace, hosts);
  store64(hosts, at);
  if (next != 0) store64(next + _linkPlace, at + _nextPlace);
  return at;
}

/// Leaves one more than a new key at [at], for whose values the system calls
/// [ended]. There was zero, so it does not matter how many bytes a key has.
void newKey(int at, int ended) {
  if (_status(createKey(at, ended)) != 0) abortProcess();
  store64(at, loadInt64(at) + 1);
}

/// Ends what a thread of the host has in the library. The system calls this when
/// such a thread ends, with its isolate.
int leaveHost(int at) {
  final shared = sharedWord();
  // Then the others are gone, and with them whoever had a lock.
  if (loadInt64(shared + sharedGone) != 0) return 0;
  if (isWindows && isEnding() != 0) return 0;
  // Frames of Dart are left if C ended the thread in a callback.
  if (loadInt64(at + isolateSuspended) != 0) return 0;
  final key = loadInt64(shared + sharedKey) - 1, lock = libraryLock();
  setThreadValue(key, at);
  final outer = swapIsolate(at);
  endAssets(0);
  closeResources();
  lockLibrary(lock);
  final next = loadInt64(at + _nextPlace), place = loadInt64(at + _linkPlace);
  store64(place, next);
  if (next != 0) store64(next + _linkPlace, place);
  unlockLibrary(lock);
  closeIsolate();
  setThreadValue(key, 0);
  swapIsolate(outer);
  // Windows can hold a lock here that a thread needs to end.
  if (!isWindows) reapStarted();
  return 0;
}

/// Adds a [record] to the workers that nobody has waited for.
void addWorker(int record) {
  final shared = sharedWord();
  int first;
  do {
    first = loadInt64(shared + sharedWorkers);
    store64(record + workerNext, first);
  } while (compareExchange(shared + sharedWorkers, first, record) != first);
}

/// Waits for the workers that have begun to end, except for those that another
/// thread already waits for. This takes the whole list, so that each record has
/// one who waits for it.
void reapWorkers() {
  final shared = sharedWord();
  int record;
  do {
    record = loadInt64(shared + sharedWorkers);
    if (loadInt64(shared + workersLeaving) == 0) return;
  } while (compareExchange(shared + sharedWorkers, record, 0) != record);
  while (record != 0) {
    final worker = record;
    record = loadInt64(worker + workerNext);
    if (loadShared(worker + workerLeaving) == 0) {
      addWorker(worker);
      continue;
    }
    if (_status(joinThread(loadInt64(worker), 0)) != 0) abortProcess();
    nativeFree(worker);
    int before;
    do {
      before = loadInt64(shared + workersLeaving);
    } while (compareExchange(shared + workersLeaving, before, before - 1) !=
        before);
  }
}

/// Ends the library when its image goes, for nobody calls it any more. What a
/// call that waits for C or a worker still needs stays. Windows tells an image
/// that a loader maps alone why it goes with [reason].
int closeHosts(int image, int call, int reason) {
  if (!_isUnloaded(reason)) return 0;
  final shared = sharedWord(), lock = libraryLock();
  if (loadInt64(shared + sharedKey) == 0 || _status(tryLibrary(lock)) != 0) {
    return 0;
  }
  if (_isIdle(shared)) {
    store64(shared + sharedGone, 1);
    _forgetWorkers(shared);
    var at = loadInt64(shared + libraryHosts);
    if (at == 0) {
      // What they share ends with the last one, so there must be one.
      at = openIsolate(0);
      store64(at + _nextPlace, 0);
    }
    final outer = swapIsolate(at);
    do {
      final next = loadInt64(at + _nextPlace);
      swapIsolate(at);
      endAssets(next == 0 ? 1 : 0);
      closeResources();
      _dropIsolate(at);
      at = next;
    } while (at != 0);
    final spare = loadInt64(shared + spareBlock);
    if (spare != 0) {
      swapIsolate(spare);
      _dropIsolate(spare);
    }
    swapIsolate(outer);
    deleteThreadKey(loadInt64(shared + sharedKey) - 1);
    if (_isShared && !isWindows) {
      final key = loadInt64(shared + sharedImageKey);
      if (key != 0) deleteThreadKey(key - 1);
    }
    store64(shared + sharedKey, 0);
    store64(shared + libraryHosts, 0);
  }
  unlockLibrary(lock);
  return 0;
}

bool _isIdle(int shared) {
  for (
    var at = loadInt64(shared + libraryHosts);
    at != 0;
    at = loadInt64(at + _nextPlace)
  ) {
    if (loadInt64(at + isolateSuspended) != 0) return false;
  }
  for (
    var at = loadInt64(shared + sharedWorkers);
    at != 0;
    at = loadInt64(at + workerNext)
  ) {
    if (loadShared(at + workerLeaving) == 0) return false;
  }
  return true;
}

void _forgetWorkers(int shared) {
  var at = loadInt64(shared + sharedWorkers);
  while (at != 0) {
    final record = at, thread = loadInt64(record);
    at = loadInt64(record + workerNext);
    if (isWindows) {
      closeHandle(thread);
    } else if (_isShared) {
      // It has left the image, but can be the one that runs this.
      detachThread(thread);
    } else {
      joinThread(thread, 0);
    }
    nativeFree(record);
  }
}

/// Unmaps all of the isolate at [at], which is that of this thread.
void _dropIsolate(int at) {
  final mapping = _Isolate(at).mapping;
  dropHeap();
  unmapPages(mapping, loadInt64(isolateTemplate() + templateMapping));
}

int isUnloaded(int reason) => _isUnloaded(reason) ? 1 : 0;

/// Whether the image goes, but not the process.
bool _isUnloaded(int reason) {
  if (!isWindows) {
    final word = loadInt64(processEnding());
    return word != 0 && loadInt64(word) == 0;
  }
  if (_isShared) return reason == 0;
  // An executable stays, so that this is the end of the process. Neither of
  // these adds a reference.
  final own = stackWords(1), first = stackWords(1);
  holdWindowsImage(6, libraryLock(), own);
  holdWindowsImage(2, 0, first);
  return loadInt64(own) != loadInt64(first) && isEnding() == 0;
}

/// Whether Windows ends the process, after which no other thread runs.
int isEnding() {
  // "ntdll" in UTF-16, and RtlDllShutdownInProgress.
  final text = stackWords(6);
  store64(text, 0x6c00640074006e);
  store64(text + 8, 0x6c);
  store64(text + 16, 0x68536c6c446c7452);
  store64(text + 24, 0x6e496e776f647475);
  store64(text + 32, 0x73736572676f7250);
  store64(text + 40, 0);
  return callWith(functionOf(moduleOf(text), text + 16), 0) & 0xff;
}

/// What the runtime calls in place of what a program does not have.
int doNothing() => 0;
