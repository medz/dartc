part of 'runtime.dart';

/// The threads of `dartc:thread`. No isolate knows them, so they have neither a
/// heap nor what catches a throw.

/// The first word of the record of a thread is its argument. A thread of the
/// system has its handle after that. One that Linux starts for a program without
/// a C library has the record at the top of its stack, as [_launch] has it.
const _threadHandle = 8, _threadRecordBytes = 16;
const _threadEnded = 40, _threadTopBytes = 48;

external int waitForHandle(int handle, int milliseconds);
external int writeTo(int file, int from, int bytes);
external Never exitGroup(int status);
external Never exitProcess(int status);
external Never exitWindows(int status);
external int standardHandle(int number);
external int writeHandle(int file, int from, int bytes, int written, int at);

/// Whether the kernel starts the threads, which a C library would not know.
const _isLaunched = _isCommand && !_isHosted;

/// A stack as [_takeStack] gives it for an isolate, which can have left the spare
/// one. Its thread may still run then.
int _threadStack() {
  final place = sharedWord() + spareStack, spare = loadInt64(place);
  if (spare != 0 && compareExchange(place, spare, 0) == spare) {
    _waitForEnd(spare + isolateStackBytes - 8);
    return spare;
  }
  final stack = mapPages(0, isolateStackBytes, 3, 0x4022, -1, 0);
  if (stack == -1 || protectPages(stack, stackGuardBytes, 0) == 0) return stack;
  // Without the guard a thread would write over what lies below.
  unmapPages(stack, isolateStackBytes);
  return -1;
}

/// Waits until the kernel has cleared the half word at [word], since the thread
/// is gone. It wakes who shares the word, whatever process that is in. The other
/// half is zero. What the thread wrote is there after that.
void _waitForEnd(int word) {
  while (true) {
    final thread = loadShared(word);
    if (thread == 0) return;
    waitOnWord(word, 0, thread, 0);
  }
}

/// Starts a thread that calls [code] with its record, and gives the record. Zero
/// if there is no memory or no thread.
int openThread(int code, int argument) {
  if (_isLinux && _isLaunched) {
    final stack = _threadStack();
    if (stack == -1) return 0;
    final top = stack + isolateStackBytes - _threadTopBytes;
    store64(top, argument);
    // The pointer of the thread, and zero for its word.
    store64(top + 16, top + 16);
    if (cloneThread(code, top, top + _threadEnded, top + 16) >= 0) return top;
    unmapPages(stack, isolateStackBytes);
    return 0;
  }
  final record = nativeAllocate(_threadRecordBytes);
  if (record == 0) return 0;
  store64(record, argument);
  if (isWindows) {
    const isReservation = 0x10000;
    final thread = createWindowsThread(
      0,
      isolateStackBytes,
      code,
      record,
      isReservation,
      0,
    );
    store64(record + _threadHandle, thread);
    if (thread != 0) return record;
  } else {
    final attributes = stackWords(8);
    startAttributes(attributes);
    setStackBytes(attributes, isolateStackBytes);
    final error = createThread(
      record + _threadHandle,
      attributes,
      code,
      record,
    );
    endAttributes(attributes);
    if (_status(error) == 0) return record;
  }
  nativeFree(record);
  return 0;
}

/// Waits until the thread of [record] has ended, and gives back what it had.
void awaitThread(int record) {
  if (_isLinux && _isLaunched) {
    _waitForEnd(record + _threadEnded);
    final stack = record + _threadTopBytes - isolateStackBytes;
    if (compareExchange(sharedWord() + spareStack, 0, stack) != 0) {
      unmapPages(stack, isolateStackBytes);
    }
    return;
  }
  final thread = loadInt64(record + _threadHandle);
  if (isWindows) {
    waitForHandle(thread, 0xffffffff);
    closeHandle(thread);
  } else {
    joinThread(thread, 0);
  }
  nativeFree(record);
}

/// Tells why a thread cannot go on, and ends the process. The [text] has its
/// length before it.
Never failThread(int text) {
  final bytes = loadInt64(text);
  if (isWindows) {
    writeHandle(standardHandle(-12), text + 8, bytes, stackWords(1), 0);
  } else {
    writeTo(2, text + 8, bytes);
  }
  if (!_isCommand) abortProcess();
  // What the program has open may be in use, so nothing closes it.
  if (isWindows) exitWindows(1);
  if (isDarwin) exitProcess(1);
  exitGroup(1);
}
