part of 'system.dart';

/// Lets writing to a pipe or connection that nobody reads fail, instead of
/// ending the program.
void ignoreBrokenPipes() {
  if (isWindows) return;
  const brokenPipe = 13;
  _setSignalHandler(brokenPipe, _ignore);
}

const _default = 0;
const _ignore = 1;

void _setSignalHandler(int signal, int handler) {
  if (isDarwin) {
    _signal(signal, handler);
  } else {
    final action = Bytes(32)..set64(0, handler);
    systemCall(_Call.setAction, signal, addressOf(action), 0, 8);
  }
}

/// A descriptor that can be read whenever [signal] arrived, which no longer has
/// its usual effect. Only [closeSignal] closes it.
int openSignal(int signal) =>
    isWindows ? _openWindowsSignal(signal) : _openPosixSignal(signal);

/// Takes what [file] of [openSignal] has. The same signal may have arrived more
/// than once.
void readSignal(int file) {
  if (isWindows) {
    _clearRecord(file);
  } else if (isDarwin) {
    PollerEvents(1).wait(file, 0);
  } else {
    readFile(file, Bytes(8), 0, 8);
  }
}

/// Ends the wait on [file]. The signal has its usual effect again once nobody
/// waits for it.
void closeSignal(int file) {
  if (!isWindows) return _closePosixSignals(currentIsolate() + 1, file);
  _closeWindowsSignal(file);
  closeFile(file);
}

/// Ends the waits of this isolate, which ends. Only a program that waits for a
/// signal has the code for that, so the list tells where it is.
void closeSignals() {
  if (isWindows) return;
  final list = loadShared(_signalList);
  if (list == 0) return;
  callFunction(loadInt64(list + _signalEnd), currentIsolate() + 1, -1);
}

// What a signal does is one for the process, so all isolates share the list of
// who waits: where it starts are its first entry, the lock of those who change
// what a signal does, the code that ends the waits of an isolate, and on Linux
// how many handlers run and the zeros that give a signal its usual effect.
//
// An entry has its signal, one more than the isolate that waits or zero, the
// descriptor, a one, and the next entry. It stays, and the next to wait for its
// signal takes it.
//
// macOS tells every queue that asks of a signal which the process ignores.
// Linux has a handler for that, which runs on whichever thread the kernel
// picks, one of another isolate or of C too. It adds the one to the counter of
// events of each entry that waits. A handler may still write to the counter of
// an entry that it found waiting, so who waits no more closes the counter only
// once no handler runs.
int get _signalList => sharedWord() + 16;
const _signalLock = 8;
const _signalEnd = 16;
const _signalHandlers = 24;
const _usualAction = 32;
const _signalListBytes = 64;

const _signalWaiter = 8;
const _signalFile = 16;
const _signalOne = 24;
const _nextSignal = 32;
const _signalBytes = 40;

/// Where the list starts, with the lock taken for [waiter]. An isolate whose
/// stack ends while it has the lock still has it when it ends its waits, and
/// finds a list that is whole: nothing between two writes to it makes an
/// object.
int _lockSignals(int waiter) {
  if (loadShared(_signalList) == 0) {
    final list = keepMemory(_signalListBytes);
    store64(
      list + _signalEnd,
      codeForThreads<Void Function(IntPtr, IntPtr)>(_closePosixSignals),
    );
    // Another isolate can be first. Its list counts.
    compareExchange(_signalList, 0, list);
  }
  final list = loadShared(_signalList);
  while (true) {
    final holder = compareExchange(list + _signalLock, 0, waiter);
    if (holder == 0 || holder == waiter) return list;
    isDarwin ? _yield() : systemCall(_Call.giveWay);
  }
}

int _openPosixSignal(int signal) {
  const restarts = 0x10000000;
  const onSignalStack = 0x08000000;
  const hasReturn = 0x04000000;
  final waiter = currentIsolate() + 1;
  final queue = isDarwin ? _openFilter(signal, _signalFilter) : 0;
  if (queue < 0) return queue;
  final action = Bytes(32);
  if (!isDarwin) {
    action
      ..set64(0, codeForThreads<Void Function(Int32)>(_onLinuxSignal))
      ..set64(8, restarts | onSignalStack | hasReturn)
      ..set64(16, signalReturn());
  }
  final list = _lockSignals(waiter);
  var entry = loadInt64(list);
  while (entry != 0 &&
      (loadInt64(entry) != signal || loadInt64(entry + _signalWaiter) != 0)) {
    entry = loadInt64(entry + _nextSignal);
  }
  if (entry == 0) {
    entry = keepMemory(_signalBytes);
    store64(entry, signal);
    store64(entry + _signalFile, -1);
    store64(entry + _signalOne, 1);
    store64(entry + _nextSignal, loadInt64(list));
    compareExchange(list, loadInt64(list), entry);
  }
  var file = queue;
  if (!isDarwin) {
    file = loadInt64(entry + _signalFile);
    if (file < 0) {
      file = systemCall(
        _Call.makeCounter,
        0,
        OpenFlags.closeOnExec | OpenFlags.nonBlocking,
      );
    }
  }
  if (file >= 0) {
    store64(entry + _signalFile, file);
    compareExchange(entry + _signalWaiter, 0, waiter);
    isDarwin
        ? _signal(signal, _ignore)
        : systemCall(_Call.setAction, signal, addressOf(action), 0, 8);
  }
  compareExchange(list + _signalLock, waiter, 0);
  return file;
}

/// Runs in place of the usual effect of [signal].
void _onLinuxSignal(int signal) {
  final list = loadShared(_signalList);
  _countHandlers(list, 1);
  for (
    var entry = loadShared(list);
    entry != 0;
    entry = loadInt64(entry + _nextSignal)
  ) {
    if (loadInt64(entry) != signal) continue;
    // An exchange, so that this comes after the count for all threads.
    if (compareExchange(entry + _signalWaiter, 0, 0) == 0) continue;
    systemCall(
      _Call.write,
      loadInt64(entry + _signalFile),
      entry + _signalOne,
      8,
    );
  }
  _countHandlers(list, -1);
}

void _countHandlers(int list, int change) {
  final place = list + _signalHandlers;
  for (var count = loadShared(place); ;) {
    final found = compareExchange(place, count, count + change);
    if (found == count) return;
    count = found;
  }
}

/// Ends the wait of [waiter] on [file], or all its waits if that is negative. A
/// signal that nobody else waits for has its usual effect first, so that none
/// is lost. That makes no object and uses none.
void _closePosixSignals(int waiter, int file) {
  final list = _lockSignals(waiter);
  for (
    var entry = loadInt64(list);
    entry != 0;
    entry = loadInt64(entry + _nextSignal)
  ) {
    if (loadInt64(entry + _signalWaiter) != waiter) continue;
    if (file >= 0 && loadInt64(entry + _signalFile) != file) continue;
    final signal = loadInt64(entry);
    var isAwaited = false;
    for (
      var other = loadInt64(list);
      other != 0;
      other = loadInt64(other + _nextSignal)
    ) {
      if (other != entry &&
          loadInt64(other) == signal &&
          loadInt64(other + _signalWaiter) != 0) {
        isAwaited = true;
      }
    }
    if (!isAwaited) {
      isDarwin
          ? _signal(signal, _default)
          : systemCall(_Call.setAction, signal, list + _usualAction, 0, 8);
    }
    compareExchange(entry + _signalWaiter, waiter, 0);
    // A handler that counts from here on finds nobody waiting.
    if (!isDarwin) {
      while (compareExchange(list + _signalHandlers, 0, 0) != 0) {
        systemCall(_Call.giveWay);
      }
    }
    _release(loadInt64(entry + _signalFile));
    store64(entry + _signalFile, -1);
  }
  compareExchange(list + _signalLock, waiter, 0);
}
