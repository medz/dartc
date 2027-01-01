part of 'runtime.dart';

/// How isolates begin and end, and where their threads and stacks come from.

/// What maps memory gives this if there is none.
external int mapPages(
  int at,
  int bytes,
  int rights,
  int flags,
  int file,
  int from,
);
external int unmapPages(int at, int bytes);
external int protectPages(int at, int bytes, int rights);

/// As [protectPages], of the C library.
external int protectMemory(int at, int bytes, int rights);

/// Starts a thread of Linux with [top] in its stack pointer. The kernel clears
/// the half word at [ended] when the thread is gone.
external int cloneThread(int code, int top, int ended, int pointer);
external int waitOnWord(int address, int action, int value, int time);
external Never exitThread(int status);

/// Ends the thread and unmaps the stack that it runs on.
external Never endThread(int stack, int bytes);

external Never leaveThread(int result);
external int currentThread();
external int startAttributes(int attributes);
external int endAttributes(int attributes);
external int setStackBytes(int attributes, int bytes);
external int setStack(int attributes, int stack, int bytes);
external int setDetached(int attributes, int isDetached);

external int createWindowsThread(
  int security,
  int bytes,
  int code,
  int argument,
  int flags,
  int number,
);
external int closeHandle(int handle);
external Never exitWindowsThread(int status);

/// The image that has an address, held by one more. That of Windows also ends
/// the thread that gives it up.
external int holdWindowsImage(int flags, int address, int image);
external Never leaveWindowsImage(int image, int status);
external int imageAt(int address, int information);
external int openImage(int name, int mode);

/// Frees the memory of the heap, if the program has one.
external void dropHeap();

/// The addresses of the block of this isolate, of what new ones start with, and
/// of what their threads run.
external int isolateState();
external int isolateTemplate();
external int isolateCode();

/// Whether the C library starts the threads of a command for Linux.
const _isHosted = bool.fromEnvironment('command.isHosted');

/// Whether a loader maps the library alone, so that a worker can hold it.
const _isShared = bool.fromEnvironment('library.isShared');
const _isCommand = _persists;

/// Where the state of a heap has the memory of an isolate for it.
const _heldPlace = isolateHeap + int.fromEnvironment('heap.held');

/// The block of an isolate.
extension type const _Isolate(int _at) {
  int get mailbox => loadInt64(_at + isolateMailbox);
  set mailbox(int to) => store64(_at + isolateMailbox, to);
  int get mapping => loadInt64(_at + isolateMapping);
  set mapping(int memory) => store64(_at + isolateMapping, memory);
  set body(int code) => store64(_at + isolateBody, code);
  set abandon(int code) => store64(_at + isolateAbandon, code);
  int get stack => loadInt64(_at + isolateStack);
  set stack(int memory) => store64(_at + isolateStack, memory);
  int get record => loadInt64(_at + isolateRecord);
  set record(int worker) => store64(_at + isolateRecord, worker);
}

/// New memory, or -1 if there is none. Little of it needs to be in use.
int mapMemory(int bytes) =>
    mapPages(0, bytes, 3, _isLinux ? 0x4022 : 0x1002, -1, 0);

/// Makes a block for [mailbox]. Zero if there is no memory.
int openIsolate(int mailbox) {
  final template = isolateTemplate();
  final place = sharedWord() + spareBlock, spare = loadInt64(place);
  final int at;
  if (spare != 0 && compareExchange(place, spare, 0) == spare) {
    // It is still in the same memory.
    final held = loadInt64(spare + _heldPlace);
    fillBytes(
      spare + isolateStackBase,
      0,
      loadInt64(template + templateCleared),
    );
    store64(spare + _heldPlace, held);
    at = spare;
  } else {
    final size = loadInt64(template + templateMapping);
    // Nothing else maps usable memory on Windows.
    final mapping = isWindows
        ? mapPages(0, size, 3, 0x1002, -1, 0)
        : mapMemory(size);
    if (mapping == -1) return 0;
    at = (mapping | loadInt64(template + templateLast)) + 1;
    _Isolate(at).mapping = mapping;
  }
  _Isolate(at).mailbox = mailbox;
  moveBytes(
    at + loadInt64(template + templatePlace),
    template + templateStart,
    loadInt64(template + templateCount),
  );
  return at;
}

/// Leaves the block and the heap of the isolate to the next one. Only one waits
/// for that, and only while its heap has the first size. All else is freed.
int closeIsolate() {
  final at = isolateState(), heap = _Heap(heapState());
  // A heap without roots has a limit alone.
  final end = heap.end, limit = heap.limit;
  final former = heap.start + heap.largest;
  var used = end < limit ? limit : end;
  if (used < former) used = former;
  if (loadInt64(at + _heldPlace) + chunkBytes >= used &&
      compareExchange(sharedWord() + spareBlock, 0, at) == 0) {
    return 0;
  }
  final mapping = _Isolate(at).mapping;
  dropHeap();
  return unmapPages(mapping, loadInt64(isolateTemplate() + templateMapping));
}

/// Gives one if a thread runs [body] with [mailbox]. If its stack is exhausted,
/// that goes on with [abandon].
int startIsolate(int mailbox, int body, int abandon) {
  final at = openIsolate(mailbox);
  if (at == 0) return 0;
  _Isolate(at).body = body;
  if (_isCommand) _Isolate(at).abandon = abandon;
  final started = !_isCommand
      ? _startWorker(at)
      : isWindows
      ? _createWindows(at, 0)
      : _isHosted
      ? _createHosted(at, 0)
      : isDarwin
      ? _createJoined(at)
      : _launch(at);
  if (started) return 1;
  unmapPages(
    _Isolate(at).mapping,
    loadInt64(isolateTemplate() + templateMapping),
  );
  return 0;
}

/// Ends the thread. Nothing after [closeIsolate] uses the block, and nothing at
/// the end the stack, which the next thread can have unless one waits already.
Never leaveIsolate() {
  final isolate = _Isolate(isolateState());
  if (!_isCommand) {
    setThreadValue(loadInt64(sharedWord() + sharedKey) - 1, 0);
    final image = loadInt64(isolate.record + workerImage);
    closeIsolate();
    if (isWindows && _isShared) leaveWindowsImage(image, 0);
  } else {
    final stack = isolate.stack;
    closeIsolate();
    if (isDarwin) _leaveJoined(stack);
    if (_isLinux && !_isHosted) {
      if (compareExchange(sharedWord() + spareStack, 0, stack) == 0) {
        exitThread(0);
      }
      endThread(stack, isolateStackBytes);
    }
  }
  if (isWindows) exitWindowsThread(0);
  leaveThread(0);
}

/// The next thread can have the [stack] after joining this. One that waited for
/// that until now is joined here, since no thread can free the stack that it
/// runs on.
void _leaveJoined(int stack) {
  // In a frame that lasts as long as the thread, and in memory after it.
  final left = stackWords(2);
  store64(left + leftThread, currentThread());
  store64(left + leftStack, stack);
  final place = sharedWord() + spareStack;
  int other;
  do {
    other = loadInt64(place);
  } while (compareExchange(place, other, left) != other);
  if (other == 0) return;
  final memory = loadInt64(other + leftStack);
  joinThread(loadInt64(other + leftThread), 0);
  unmapPages(memory, isolateStackBytes);
}

/// The stack that another thread left, or a new one. -1 if there is none. The
/// system maps and unmaps a stack of this size for longer than it takes to
/// start a thread.
int _takeStack() {
  final place = sharedWord() + spareStack, spare = loadInt64(place);
  if (spare != 0 && compareExchange(place, spare, 0) == spare) {
    if (isDarwin) {
      final stack = loadInt64(spare + leftStack);
      joinThread(loadInt64(spare + leftThread), 0);
      return stack;
    }
    // The thread that left it may still run on it.
    final word = spare + isolateStackBytes - 8;
    while (true) {
      final thread = loadUint32(word);
      if (thread == 0) return spare;
      final error = waitOnWord(word, 0, thread, 0);
      // A signal came, or the word has changed.
      if (error != 0 && error != -4 && error != -11) abortProcess();
    }
  }
  return _mapStack();
}

/// A new stack with a guard below it, or -1. Without the guard a thread would
/// write over what lies there.
int _mapStack() {
  // PROT_READ | PROT_WRITE, and MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE.
  final stack = isDarwin
      ? mapMemory(isolateStackBytes)
      : mapPages(0, isolateStackBytes, 3, 0x4022, -1, 0);
  if (stack == -1) return stack;
  final status = isDarwin
      ? protectMemory(stack, stackGuardBytes, 0)
      : protectPages(stack, stackGuardBytes, 0);
  if (_status(status) == 0) return stack;
  unmapPages(stack, isolateStackBytes);
  return -1;
}

/// The top of the new stack has the word that the kernel clears at the end, when
/// the stack may be gone. What a C library would set up for the word of the
/// thread lies right below: the thread pointer of x64 points to itself, and the
/// word is before it there and after it on ARM64.
bool _launch(int at) {
  final stack = _takeStack();
  if (stack == -1) return false;
  _Isolate(at).stack = stack;
  final top = stack + isolateStackBytes - 48;
  store64(top, at);
  store64(top + 16, top + 16);
  store64(top + (isArm64 ? 32 : 8), 0);
  if (cloneThread(isolateCode(), top, top + 40, top + 16) >= 0) return true;
  unmapPages(stack, isolateStackBytes);
  return false;
}

bool _createJoined(int at) {
  final stack = _takeStack();
  if (stack == -1) return false;
  _Isolate(at).stack = stack;
  final attributes = stackWords(8), thread = stackWords(1);
  startAttributes(attributes);
  setStack(attributes, stack, isolateStackBytes);
  if (_status(createThread(thread, attributes, isolateCode(), at)) == 0) {
    return true;
  }
  unmapPages(stack, isolateStackBytes);
  return false;
}

/// Starts a thread of the C library for the block at [at]. It has its handle in
/// the [record] of a worker, and nobody waits for one that has none.
bool _createHosted(int at, int record) {
  final attributes = stackWords(8);
  final thread = _isCommand ? stackWords(1) : record;
  startAttributes(attributes);
  setStackBytes(attributes, isolateStackBytes);
  if (_isCommand) setDetached(attributes, 1);
  final error = createThread(thread, attributes, isolateCode(), at);
  if (!_isCommand) endAttributes(attributes);
  return _status(error) == 0;
}

/// As [_createHosted] on Windows.
bool _createWindows(int at, int record) {
  const isReservation = 0x10000;
  final thread = createWindowsThread(
    0,
    isolateStackBytes,
    isolateCode(),
    at,
    isReservation,
    0,
  );
  if (_isCommand) {
    closeHandle(thread);
  } else {
    store64(record, thread);
  }
  return thread != 0;
}

/// Starts a worker of a library, which holds the image of that while it runs,
/// and waits for those that have begun to end.
bool _startWorker(int at) {
  final record = nativeAllocate(workerRecordBytes);
  if (record == 0) return false;
  store64(record + workerLeaving, 0);
  if (!_isShared || _holdImage(record + workerImage)) {
    _Isolate(at).record = record;
    if (isWindows ? _createWindows(at, record) : _createHosted(at, record)) {
      addWorker(record);
      reapWorkers();
      return true;
    }
    if (_isShared) closeLibrary(loadInt64(record + workerImage));
  }
  nativeFree(record);
  return false;
}

/// Writes to [place] the handle of the image that this is in.
bool _holdImage(int place) {
  if (isWindows) {
    const isAddress = 4;
    return _status(holdWindowsImage(isAddress, isolateCode(), place)) != 0;
  }
  final information = stackWords(4);
  if (_status(imageAt(isolateCode(), information)) == 0) return false;
  // RTLD_NOW and RTLD_NOLOAD.
  final image = openImage(loadInt64(information), isDarwin ? 0x12 : 6);
  store64(place, image);
  return image != 0;
}
