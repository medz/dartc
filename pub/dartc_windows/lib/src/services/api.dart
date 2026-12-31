part of '../../services.dart';

final _consoleMode = windowsFunction('GetConsoleMode');
final _standardHandle = windowsFunction('GetStdHandle');
final _writeFile = windowsFunction('WriteFile');
final _writeConsole = windowsFunction('WriteConsoleW');
final _toWide = windowsFunction('MultiByteToWideChar');
final _fromWide = windowsFunction('WideCharToMultiByte');
final _virtualAllocate = windowsFunction('VirtualAlloc');
final _virtualFree = windowsFunction('VirtualFree');
final _virtualQuery = windowsFunction('VirtualQuery');
final _virtualDiscard = windowsFunction('DiscardVirtualMemory');
final _processHeap = windowsFunction('GetProcessHeap');
final _heapAllocate = windowsFunction('HeapAlloc');
final _heapFree = windowsFunction('HeapFree');
final _moveMemory = windowsFunction('RtlMoveMemory');
final _fillMemory = windowsFunction('RtlFillMemory');
final _counter = windowsFunction('QueryPerformanceCounter');
final _frequency = windowsFunction('QueryPerformanceFrequency');
final _systemTime = windowsFunction('GetSystemTimePreciseAsFileTime');
final _acquire = windowsFunction('AcquireSRWLockExclusive');
final _tryAcquire = windowsFunction('TryAcquireSRWLockExclusive');
final _release = windowsFunction('ReleaseSRWLockExclusive');
final _sleepOnCondition = windowsFunction('SleepConditionVariableSRW');
final _wakeAll = windowsFunction('WakeAllConditionVariable');
final _wakeCondition = windowsFunction('WakeConditionVariable');
final _waitForObject = windowsFunction('WaitForSingleObject');
final _threadId = windowsFunction('GetCurrentThreadId');
final _processAffinity = windowsFunction('GetProcessAffinityMask');
final _processors = windowsFunction('GetActiveProcessorCount');
final _exitProcess = windowsFunction('ExitProcess');
final _terminateProcess = windowsFunction('TerminateProcess');
final _makeKey = windowsFunction('TlsAlloc');
final _setKey = windowsFunction('TlsSetValue');
final _readKey = windowsFunction('TlsGetValue');

// The values of fibers. A library has these, since someone hears of their end.
final _makeHostKey = windowsFunction('FlsAlloc');
final _freeHostKey = windowsFunction('FlsFree');
final _setHostKey = windowsFunction('FlsSetValue');
final _readHostKey = windowsFunction('FlsGetValue');
final _addHandler = windowsFunction('AddVectoredExceptionHandler');
final _guarantee = windowsFunction('SetThreadStackGuarantee');

/// What a program for Windows has in place of a C library.
final class const WindowsServices() implements SystemServices {
  @override
  Map<Declaration, int> get calls => _serviceCalls;

  @override
  Map<Declaration, LirFunction Function()> bodies({
    required String Function(Declaration) symbol,
    required bool isCommand,
    required bool foreign,
    required bool workers,
    required bool resources,
  }) => _services(isCommand: isCommand, workers: workers, resources: resources);
}

/// What the bodies of [_services] call, with how many arguments.
final _serviceCalls = {
  windowsLastError: 0,
  _consoleMode: 2,
  _standardHandle: 1,
  _writeFile: 5,
  _writeConsole: 5,
  _toWide: 6,
  _fromWide: 8,
  _virtualAllocate: 4,
  _virtualFree: 3,
  _virtualQuery: 3,
  exhaustHeap: 0,
  _virtualDiscard: 2,
  _processHeap: 0,
  _heapAllocate: 3,
  _heapFree: 3,
  _moveMemory: 3,
  _fillMemory: 3,
  _counter: 1,
  _frequency: 1,
  _systemTime: 1,
  _acquire: 1,
  _tryAcquire: 1,
  _release: 1,
  _sleepOnCondition: 4,
  _wakeAll: 1,
  _wakeCondition: 1,
  windowsCreateThread: 6,
  _waitForObject: 2,
  windowsCloseHandle: 1,
  _threadId: 0,
  _processAffinity: 3,
  _processors: 1,
  _exitProcess: 1,
  _terminateProcess: 2,
  windowsExitThread: 1,
  _makeKey: 0,
  _makeHostKey: 1,
  _freeHostKey: 1,
  _setHostKey: 2,
  _readHostKey: 1,
  _setKey: 2,
  _readKey: 1,
  _addHandler: 2,
  _guarantee: 1,
  _commandLine: 0,
  _output: 3,
  lockMutex: 1,
  unlockMutex: 1,
  tryMutex: 1,
  abortProcess: 0,
  systemThreadId: 0,
  closeResourcesAtExit: 0,
  closePool: 1,
  ..._windowsLibraryCalls,
};

const _output = Declaration(library: 'libc', name: 'write');
const _outputVectors = Declaration(library: 'libc', name: 'writev');
const _isTerminal = Declaration(library: 'libc', name: 'isatty');

// The process itself, and a wait without an end.
const _thisProcess = -1, _forever = 0xffffffff;

/// Private implementations of what this package's code calls, from functions
/// of the Windows API. They differ from those of a C library in that a failed
/// call gives the negated error.
Map<Declaration, LirFunction Function()> _services({
  required bool isCommand,
  required bool workers,
  required bool resources,
}) => {
  _output: _writeOutput,
  _outputVectors: _writeFirst,
  _isTerminal: () => _wrap(_isTerminal, 1, (b, p) {
    final [fd] = p;
    final mode = b.add(StackSpace(8));
    final status = b.status(_consoleMode, [b._standard(fd), mode]);
    return b.add(UnsignedLessI64(b.number(0), status));
  }),
  mapPages: _mapMemory,
  protectPages: () => _wrap(protectPages, 3, (b, p) {
    final [address, bytes, _] = p;
    final [commit, access] = [b.number(0x1000), b.number(4)];
    final at = b.call(_virtualAllocate, [address, bytes, commit, access]);
    return b.add(EqualI64(at, b.number(0)));
  }),
  retirePages: _retireMemory,
  discardPages: () => _wrap(discardPages, 3, (b, p) {
    final [address, bytes, _] = p;
    return b.call(_virtualDiscard, [address, bytes]);
  }),
  unmapPages: () => _wrap(unmapPages, 2, (b, p) {
    final [address, _] = p;
    return b.call(_virtualFree, [address, b.number(0), b.number(0x8000)]);
  }),
  nativeAllocate: () => _wrap(nativeAllocate, 1, (b, p) {
    final [bytes] = p;
    return b.call(_heapAllocate, [
      b.call(_processHeap, []),
      b.number(0),
      bytes,
    ]);
  }),
  nativeFree: () => _wrap(nativeFree, 1, (b, p) {
    final [address] = p;
    return b.call(_heapFree, [b.call(_processHeap, []), b.number(0), address]);
  }),
  moveBytes: () => _wrap(moveBytes, 3, (b, p) {
    final [to, from, bytes] = p;
    b.call(_moveMemory, [to, from, bytes]);
    return to;
  }),
  Declaration(library: 'libc', name: 'memset'): () =>
      _wrap(Declaration(library: 'libc', name: 'memset'), 3, (b, p) {
        final [to, byte, bytes] = p;
        b.call(_fillMemory, [to, bytes, byte]);
        return to;
      }),
  clockTime: _readClock,
  systemSetting: _countProcessors,
  ..._windowsLocks,
  ..._windowsLibraries,
  systemThreadId: () => _wrap(systemThreadId, 0, (b, _) {
    return b.add(ZeroExtendI32(b.call(_threadId, [])));
  }),
  ..._threadKeys(isCommand: isCommand),
  systemRecursiveLock: () => enterRecursive(tryOnly: false),
  systemRecursiveTry: () => enterRecursive(tryOnly: true),
  systemRecursiveUnlock: leaveRecursive,
  // As abort of the C runtime does, without its message.
  abortProcess: () => _wrap(abortProcess, 0, (b, _) {
    return b.call(_terminateProcess, [b.number(_thisProcess), b.number(3)]);
  }),
  terminateCommand: () => terminateBody(_exitProcess, workers, resources),
};

/// The values of threads, which are those of fibers in a library.
Map<Declaration, LirFunction Function()> _threadKeys({
  required bool isCommand,
}) => {
  makeThreadKey: () => _wrap(makeThreadKey, 2, (b, p) {
    final [address, ended] = p;
    if (isCommand) {
      b.write(address, 0, b.call(_makeKey, []));
      return b.number(0);
    }
    final key = b.status(_makeHostKey, [ended]);
    b.write(address, 0, key);
    return b.add(EqualI64(key, b.number(0xffffffff)));
  }),
  deleteThreadKey: () =>
      _wrap(deleteThreadKey, 1, (b, p) => b.call(_freeHostKey, p)),
  setThreadValue: () => _wrap(setThreadValue, 2, (b, p) {
    if (isCommand) return b.call(_setKey, p);
    return b.add(EqualI64(b.status(_setHostKey, p), b.number(0)));
  }),
  threadValue: () => _wrap(threadValue, 1, (b, p) {
    return b.call(isCommand ? _readKey : _readHostKey, p);
  }),
};

/// Slim locks and condition variables start as zero and need no release.
final Map<Declaration, LirFunction Function()> _windowsLocks = {
  for (final (service, function) in [
    (lockMutex, _acquire),
    (unlockMutex, _release),
    (wakeAllWaiters, _wakeAll),
    (wakeWaiter, _wakeCondition),
  ])
    service: () => _wrap(service, 1, (b, p) => b.call(function, p)),
  tryMutex: () => _wrap(tryMutex, 1, (b, p) {
    final [lock] = p;
    // A BOOLEAN is one byte of the result.
    final taken = b.add(AndI64(b.call(_tryAcquire, [lock]), b.number(0xff)));
    return b.add(EqualI64(taken, b.number(0)));
  }),
  waitCondition: () => _wrap(waitCondition, 2, (b, p) {
    final [condition, lock] = p;
    return b.call(_sleepOnCondition, [
      condition,
      lock,
      b.number(_forever),
      b.number(0),
    ]);
  }),
  createThread: _createWorker,
  joinThread: () => _wrap(joinThread, 2, (b, p) {
    final [handle, _] = p;
    final status = b.status(_waitForObject, [handle, b.number(_forever)]);
    b.call(windowsCloseHandle, [handle]);
    return status;
  }),
};

LirFunction _wrap(
  Declaration id,
  int arity,
  ValueId Function(WordBlock, List<ValueId>) body,
) {
  final f = WordBuilder(id), b = f.block(arity);
  b.end = Return(body(b, b.parameters));
  return f.finish();
}

extension on WordBlock {
  /// The handle of descriptor [fd], from 0 to 2.
  ValueId _standard(ValueId fd) =>
      call(_standardHandle, [add(SubI64(number(-10), fd))]);
}

/// Pages for use at once, or addresses that [protectPages] makes usable.
LirFunction _mapMemory() => _wrap(mapPages, 6, (b, p) {
  final [address, bytes, access, _, _, _] = p;
  final kind = b.add(SelectI64(access, b.number(0x3000), b.number(0x2000)));
  final at = b.call(_virtualAllocate, [address, bytes, kind, b.number(4)]);
  return b.add(SelectI64(at, at, b.number(-1)));
});

LirFunction _retireMemory() => _wrap(retirePages, 2, (b, p) {
  final [address, bytes] = p;
  return b.call(_virtualFree, [address, bytes, b.number(0x4000)]);
});

const _brokenPipe = windowsBrokenPipe, _closingPipe = 232;

/// Writes to a file or pipe as it is. A console takes UTF-16, so that what it
/// shows does not depend on its code page.
LirFunction _writeOutput() {
  const longest = 1 << 30, converted = 4096;
  final f = WordBuilder(_output), start = f.block(3);
  final file = f.block(), console = f.block(), finish = f.block(2);
  final [fd, bytes, count] = start.parameters;
  final done = start.add(StackSpace(8)), zero = start.number(0);
  final handle = start._standard(fd);
  start.end = Branch(
    start.status(_consoleMode, [handle, done]),
    console.edge(),
    file.edge(),
  );
  final size = minimum(file, count, file.number(longest));
  final written = file.status(_writeFile, [handle, bytes, size, done, zero]);
  file.end = Jump(finish.edge([written, file.add(LoadWord(done, .word32))]));

  // A character that does not end in this part belongs to the next one.
  final whole = f.block(), cut = f.block(1), send = f.block(1);
  final limit = console.number(converted);
  console.end = Branch(
    console.add(SignedLessI64(limit, count)),
    cut.edge([limit]),
    whole.edge(),
  );
  whole.end = Jump(send.edge([count]));
  final end = cut.parameters.single;
  final next = cut.add(LoadWord(cut.add(AddI64(bytes, end)), .byte));
  final inside = cut.add(
    EqualI64(cut.add(AndI64(next, cut.number(0xc0))), cut.number(0x80)),
  );
  cut.end = Branch(inside, cut.edge([cut.offset(end, -1)]), send.edge([end]));
  final part = send.parameters.single;
  final text = send.add(StackSpace(2 * converted));
  final units = send.status(_toWide, [
    send.number(_utf8),
    zero,
    bytes,
    part,
    text,
    limit,
  ]);
  final shown = send.status(_writeConsole, [handle, text, units, done, zero]);
  send.end = Jump(finish.edge([shown, part]));
  _finishCall(f, finish);
  return f.finish();
}

const _utf8 = 65001;

/// Returns the second parameter of [finish] if the first one tells success,
/// and else the negated error.
void _finishCall(WordBuilder f, WordBlock finish) {
  final failed = f.block()..cold = true, done = f.block();
  final [status, result] = finish.parameters;
  finish.end = Branch(status, done.edge(), failed.edge());
  done.end = Return(result);
  final error = failed.status(windowsLastError, []);
  final closing = failed.add(EqualI64(error, failed.number(_closingPipe)));
  final told = failed.add(
    SelectI64(closing, failed.number(_brokenPipe), error),
  );
  failed.end = Return(failed.add(SubI64(failed.number(0), told)));
}

/// Writes the first vector. The caller goes on with the rest, as after any
/// write that ends early.
LirFunction _writeFirst() => _wrap(_outputVectors, 3, (b, p) {
  final [fd, vectors, _] = p;
  return b.call(_output, [fd, b.read(vectors, 0), b.read(vectors, 8)]);
});

/// Clock 0 counts from 1970, and any other one from the start of the system.
LirFunction _readClock() {
  // Between 1601 and 1970, in units of 100 ns.
  const epoch = 116444736000000000, units = 10000000;
  final f = WordBuilder(clockTime), start = f.block(2);
  final wall = f.block(), steady = f.block();
  final [clock, sample] = start.parameters;
  start.end = Branch(clock, steady.edge(), wall.edge());
  void store(WordBlock b, ValueId ticks, ValueId rate) {
    final seconds = b.add(UnsignedDivideI64(ticks, rate));
    final rest = b.add(SubProductI64(ticks, seconds, rate));
    final nanos = b.add(MulI64(rest, b.number(ticksPerSecond)));
    b
      ..write(sample, 0, seconds)
      ..write(sample, 8, b.add(UnsignedDivideI64(nanos, rate)))
      ..end = Return(b.number(0));
  }

  wall.call(_systemTime, [sample]);
  store(wall, wall.offset(wall.read(sample, 0), -epoch), wall.number(units));
  final rate = steady.offset(sample, 8);
  steady
    ..call(_counter, [sample])
    ..call(_frequency, [rate]);
  store(steady, steady.read(sample, 0), steady.read(rate, 0));
  return f.finish();
}

/// The processors that this process may use. Its mask is empty if they belong
/// to several groups.
LirFunction _countProcessors() {
  final f = WordBuilder(systemSetting), start = f.block(1);
  final one = f.block(), several = f.block();
  final masks = start.add(StackSpace(16));
  start.write(masks, 0, start.number(0));
  start.call(_processAffinity, [
    start.number(_thisProcess),
    masks,
    start.offset(masks, 8),
  ]);
  final mask = start.read(masks, 0);
  start.end = Branch(mask, one.edge(), several.edge());
  one.end = Return(one.add(PopulationI64(mask)));
  const allGroups = 0xffff;
  several.end = Return(
    several.status(_processors, [several.number(allGroups)]),
  );
  return f.finish();
}

/// Only a task that fits in a small part of its stack goes to a worker.
LirFunction _createWorker() => _wrap(createThread, 4, (b, p) {
  final [handle, _, entry, node] = p;
  const stack = 256 * 1024, isReservation = 0x10000;
  final zero = b.number(0);
  final thread = b.call(windowsCreateThread, [
    zero,
    b.number(stack),
    entry,
    node,
    b.number(isReservation),
    zero,
  ]);
  b.write(handle, 0, thread);
  return b.add(EqualI64(thread, zero));
});
