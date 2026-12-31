part of 'system.dart';

// Protections and flags of `mmap`.
const _readable = 1;
const _writable = 2;
const _executable = 4;
const _private = 2;
const _fixed = 0x10;
int get _anonymous => isDarwin ? 0x1000 : 0x20;

/// New memory of [bytes] that holds zeros and does not belong to the collector.
int mapMemory(int bytes) {
  if (isWindows) return _mapWindows(bytes);
  return _map(0, bytes, _readable | _writable, _private | _anonymous, -1);
}

const chunkBytes = 1 << 16;

/// As [mapMemory] for [chunkBytes] that start at a multiple of them.
int mapChunk() {
  // Every address that Windows gives is such a multiple.
  if (isWindows) return _mapWindows(chunkBytes);
  final start = mapMemory(2 * chunkBytes);
  final address = (start + chunkBytes - 1) & -chunkBytes;
  if (address > start) _unmap(start, address - start);
  _unmap(address + chunkBytes, start + chunkBytes - address);
  return address;
}

/// Memory of C until [freeMemory], without which nothing can go on.
int needMemory(int bytes) {
  final address = allocateMemory(bytes);
  if (address == 0) _abort();
  return address;
}

/// Memory of [bytes], a multiple of eight, that holds zeros and that the process
/// keeps.
int keepMemory(int bytes) {
  // What is left up to the next multiple, which is nothing at the first call.
  if (-_kept & (chunkBytes - 1) < bytes) {
    _kept = mapChunk();
  }
  final address = _kept;
  _kept += bytes;
  return address;
}

var _kept = 0;

// A closed mailbox can still have senders. Its address and the records
// for its waits must last until all workers have left the library.
int get _mailboxMemory => sharedWord() + 72;

int keepMailboxMemory(int bytes) {
  if (!isLibrary || currentIsolate() == 0) return keepMemory(bytes);
  final node = needMemory(8 + bytes);
  Bytes.at(node + 8, bytes).fill(0, bytes, 0);
  while (true) {
    final first = loadInt64(_mailboxMemory);
    store64(node, first);
    if (compareExchange(_mailboxMemory, first, node) == first) return node + 8;
  }
}

void freeMailboxMemory() {
  var node = loadInt64(_mailboxMemory);
  while (node != 0) {
    final next = loadInt64(node);
    freeMemory(node);
    node = next;
  }
}

/// Gives back all that one call of [mapMemory] gave.
void unmapMemory(int address, int bytes) {
  isWindows ? _unmapWindows(address) : _unmap(address, bytes);
}

void _unmap(int address, int bytes) {
  isDarwin ? _munmap(address, bytes) : systemCall(_Call.unmap, address, bytes);
}

int _mapWindows(int bytes) {
  const reservedAndCommitted = 0x3000;
  const readWrite = 4;
  final address = _allocatePages(0, bytes, reservedAndCommitted, readWrite);
  if (address == 0) _abort();
  return address;
}

void _unmapWindows(int address) {
  const releases = 0x8000;
  _freePages(address, 0, releases);
}

/// Nothing can go on without this memory.
int _map(int address, int bytes, int protection, int flags, int file) {
  final result = _tryMap(address, bytes, protection, flags, file);
  if (result < 0 && result >= -4095) _abort();
  return result;
}

/// The largest pages that a kernel of this processor has.
int get pageBytes => isArm64 ? 1 << 16 : 1 << 12;

/// Copies [length] bytes, at least two pages, from memory that nobody reads
/// again before it is written. On Linux the pages themselves move. For that both
/// addresses must be as far from the start of a page.
void takeMemory(int to, int from, int length) {
  final target = Bytes.at(to, length), source = Bytes.at(from, length);
  if (isDarwin || isWindows) return target.copy(0, source, 0, length);
  const canMove = 1, isFixed = 2, leavesZeros = 4;
  final start = -from & (pageBytes - 1);
  final size = length - start & -pageBytes, end = start + size;
  target
    ..copy(0, source, 0, start)
    ..copy(end, source, end, length - end);
  // The pages first go where nothing is. Nothing has changed if that fails, as
  // before Linux 5.7 or where the source is in several mappings. A move to the
  // target that failed could leave a hole there for another thread.
  final between = _remap(from + start, size, canMove | leavesZeros, 0);
  if (between == 0) return target.copy(start, source, start, size);
  if (_remap(between, size, canMove | isFixed, to + start) != 0) return;
  // The process has too many mappings, which the kernel sees before it changes
  // the target.
  target.copy(start, Bytes.at(between, size), 0, size);
  unmapMemory(between, size);
}

/// Where the pages are now, or 0 if they did not move.
int _remap(int from, int size, int flags, int to) {
  final result = systemCall(_Call.remap, from, size, size, flags, to);
  return result < 0 && result >= -4095 ? 0 : result;
}

int _tryMap(int address, int bytes, int protection, int flags, int file) =>
    isDarwin
    ? _mmap(address, bytes, protection, flags, file, 0)
    : systemCall(_Call.map, address, bytes, protection, flags, file, 0);

/// Lets Windows run what the pages at [address] hold, which then stays.
bool _makeCode(int address, int bytes) {
  const executeRead = 0x20;
  final before = addressOf(Bytes(4));
  if (_protectPages(address, bytes, executeRead, before) == 0) return false;
  _flushCode(_thisProcess, address, bytes);
  return true;
}

/// What one thread waits for at the first descriptor, until another calls
/// [wake] with the second. The next isolate can have it.
(int, int) openWait() => isWindows ? _openWindowsWait() : _makeSharedPipe();

/// Sends the byte at [place], whose value does not matter.
void wake(int signal, int place) {
  isWindows
      ? _wakeRecord(signal)
      : isDarwin
      ? _write(signal, place, 1)
      : systemCall(_Call.write, signal, place, 1);
}

void clearWait(int signal) {
  isWindows ? _clearRecord(signal) : readFile(signal, Bytes(8), 0, 8);
}

/// Closes what [openWait] gave, which is the same descriptor twice on Windows.
void closeWait(int reader, int signal) {
  closeFile(reader);
  if (signal != reader) closeFile(signal);
}

/// A function of C, made while the program runs, that goes on with another
/// one. That finds a number, the address of a mailbox and that of the isolate
/// in a register that has no argument.
///
/// The processor gives code no address but its own, so each function needs a
/// copy of [trampolines] with other data next to it.
final class Trampoline._(final int code, final int _data) {
  static const _count = 64;
  static const _codeBytes = 12;
  static const _dataBytes = 32;
  static const _isolate = 24;

  /// How far behind the first function the data is.
  static const _distance = 1 << 16;

  static final _free = <Trampoline>[];

  factory open(int target, int index, int mailbox) {
    if (_free.isEmpty) {
      _offer(_sharesPages ? _takePage() : _newPage());
    }
    final trampoline = _free.removeLast();
    store64(trampoline._data, target);
    store64(trampoline._data + 8, index);
    store64(trampoline._data + 16, mailbox);
    store64(trampoline._data + _isolate, currentIsolate());
    return trampoline;
  }

  void close() => _free.add(this);

  // An isolate of a library leaves its pages to the next one. All are in a list,
  // which only grows. After the data of its functions, a page has the start of
  // the page behind it, the number of the function to use next, what [mapMemory]
  // gave and whether an isolate has the page.
  static const _behind = _distance + _count * _dataBytes;
  static const _next = _behind + 8, _mapped = _behind + 16;
  static bool get _sharesPages => isLibrary && currentIsolate() != 0;

  /// Whether an isolate has [page]. On macOS a page starts where the program has
  /// the code, but only a multiple of 8 can be compared and exchanged.
  static int _isTaken(int page) => page + _behind + 31 & -8;
  static int get _first => sharedWord() + 112;
  static final _ownPages = <int>[];

  /// What a function of an isolate that ended has instead of one. No thread is
  /// ever in it, so a call ends the process.
  static const _gone = 1;

  /// Makes the functions of [page] free, so that those which nobody had for the
  /// longest time come first.
  static void _offer(int page) {
    final next = _sharesPages ? loadInt64(page + _next) : 0;
    if (_sharesPages) _ownPages.add(page);
    for (var i = _count - 1; i >= 0; i--) {
      final at = (next + i) % _count;
      final data = page + _distance + at * _dataBytes;
      _free.add(._(page + at * _codeBytes, data));
    }
  }

  /// A page that another isolate left, or else a new one.
  static int _takePage() {
    var page = loadShared(_first);
    while (page != 0) {
      if (compareExchange(_isTaken(page), 0, 1) == 0) return page;
      page = loadInt64(page + _behind);
    }
    page = _newPage();
    store64(_isTaken(page), 1);
    while (true) {
      final first = loadShared(_first);
      store64(page + _behind, first);
      if (compareExchange(_first, first, page) == first) return page;
    }
  }

  static int _newPage() {
    final code = mapMemory(2 * _distance);
    final start = isDarwin
        ? _shareCode(code)
        : isWindows
        ? _writeCode(code)
        : _copyCode(code);
    if (_sharesPages) store64(start + _mapped, code);
    return start;
  }

  /// Maps the signed pages of the program once more, at [target].
  static int _shareCode(int target) {
    final pageBytes = isArm64 ? 1 << 14 : 1 << 12;
    final source = trampolines();
    final first = source & -pageBytes;
    final end = source + _count * _codeBytes;
    final place = Bytes(8)..set64(0, target);
    final rights = Bytes(8);
    const replaces = 0x4000;
    const sharedByChildren = 0;
    final error = _vmRemap(
      _task,
      addressOf(place),
      end - first,
      0,
      replaces,
      _task,
      first,
      0,
      addressOf(rights),
      addressOf(rights) + 4,
      sharedByChildren,
    );
    if (error != 0) _abort();
    return target + source - first;
  }

  /// Fills the pages at [target], which nothing can change afterwards.
  static int _writeCode(int target) {
    const bytes = _count * _codeBytes;
    Bytes.at(target, bytes).copy(0, Bytes.at(trampolines(), bytes), 0, bytes);
    if (!_makeCode(target, bytes)) _abort();
    return target;
  }

  /// Maps a file with the code at [target], as the loader does.
  static int _copyCode(int target) {
    const closeOnExec = 1;
    const bytes = _count * _codeBytes;
    final name = toCString('dartc');
    final file = systemCall(_Call.makeMemoryFile, addressOf(name), closeOnExec);
    if (systemCall(_Call.write, file, trampolines(), bytes) != bytes) {
      _abort();
    }
    _map(target, bytes, _readable | _executable, _private | _fixed, file);
    systemCall(_Call.close, file);
    return target;
  }
}

/// Takes all functions of C from the isolate, which ends. A call of one that C
/// still has ends the process, until enough others were made to need it again.
void leaveTrampolines() {
  for (final page in Trampoline._ownPages) {
    final next = loadInt64(page + Trampoline._next);
    var used = 0;
    for (var i = 0; i < Trampoline._count; i++) {
      final at = (next + i) % Trampoline._count;
      final isolate =
          page +
          Trampoline._distance +
          at * Trampoline._dataBytes +
          Trampoline._isolate;
      if (loadInt64(isolate) <= Trampoline._gone) continue;
      store64(isolate, Trampoline._gone);
      used = i + 1;
    }
    store64(page + Trampoline._next, (next + used) % Trampoline._count);
    compareExchange(Trampoline._isTaken(page), 1, 0);
  }
  Trampoline._ownPages.clear();
}

/// Unmaps the pages of all isolates of a library, which have ended.
void freeTrampolines() {
  var page = loadInt64(Trampoline._first);
  while (page != 0) {
    final behind = loadInt64(page + Trampoline._behind);
    unmapMemory(loadInt64(page + Trampoline._mapped), 2 * Trampoline._distance);
    page = behind;
  }
}

Never _abort() {
  const aborted = 6, killed = 9;
  // A handler of the program for the first signal can return.
  for (var signal = aborted; ; signal = killed) {
    if (isDarwin) {
      _abortProcess();
    } else if (isWindows) {
      // What `abort` of C ends with.
      _exitAtOnce(3);
    } else {
      systemCall(_Call.kill, systemCall(_Call.processId), signal);
    }
  }
}
