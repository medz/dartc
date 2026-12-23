part of 'system.dart';

// Protections and flags of `mmap`.
const _readable = 1;
const _writable = 2;
const _executable = 4;
const _private = 2;
const _fixed = 0x10;
int get _anonymous => isDarwin ? 0x1000 : 0x20;

/// New memory of [bytes] that holds zeros and does not belong to the collector.
/// It starts at a multiple of [alignment], a power of two.
int mapMemory(int bytes, {int alignment = 1}) {
  if (isWindows) return _mapWindows(bytes, alignment);
  final size = alignment == 1 ? bytes : bytes + alignment;
  final flags = _private | _anonymous;
  final start = _map(0, size, _readable | _writable, flags, -1);
  if (alignment == 1) return start;
  final address = (start + alignment - 1) & -alignment;
  if (address > start) _unmap(start, address - start);
  if (address < start + alignment) {
    _unmap(address + bytes, start + alignment - address);
  }
  return address;
}

/// Memory of C until [freeMemory], without which nothing can go on.
int needMemory(int bytes) {
  final address = allocateMemory(bytes);
  if (address == 0) _abort();
  return address;
}

/// Memory of [bytes], a multiple of eight, that the process keeps.
int keepMemory(int bytes) {
  if (_kept & (_keptBytes - 1) == 0 ||
      (_kept & (_keptBytes - 1)) + bytes > _keptBytes) {
    _kept = mapMemory(_keptBytes, alignment: _keptBytes);
  }
  final address = _kept;
  _kept += bytes;
  return address;
}

const _keptBytes = 1 << 14;
var _kept = 0;

/// Gives back all that one call of [mapMemory] gave.
void unmapMemory(int address, int bytes) {
  isWindows ? _unmapWindows(address) : _unmap(address, bytes);
}

void _unmap(int address, int bytes) {
  isDarwin ? _munmap(address, bytes) : systemCall(_Call.unmap, address, bytes);
}

/// Every address that Windows gives is a multiple of 64 KiB.
int _mapWindows(int bytes, int alignment) {
  assert(alignment <= 1 << 16);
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
/// [wake] with the second.
(int, int) openWait() => isWindows ? _openWindowsWait() : makePipe();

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

  /// How far behind the first function the data is.
  static const _distance = 1 << 16;

  static final _free = <Trampoline>[];

  factory open(int target, int index, int mailbox) {
    if (_free.isEmpty) _add();
    final trampoline = _free.removeLast();
    store64(trampoline._data, target);
    store64(trampoline._data + 8, index);
    store64(trampoline._data + 16, mailbox);
    store64(trampoline._data + 24, currentIsolate());
    return trampoline;
  }

  void close() => _free.add(this);

  static void _add() {
    final code = mapMemory(2 * _distance);
    final start = isDarwin
        ? _shareCode(code)
        : isWindows
        ? _writeCode(code)
        : _copyCode(code);
    for (var i = _count - 1; i >= 0; i--) {
      _free.add(._(start + i * _codeBytes, start + _distance + i * _dataBytes));
    }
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

Never _abort() {
  if (isDarwin) {
    _abortProcess();
  } else if (isWindows) {
    // What `abort` of C ends with.
    _exitProcess(3);
  } else {
    const aborted = 6;
    systemCall(_Call.kill, systemCall(_Call.processId), aborted);
  }
  throw StateError('The process goes on after a signal to abort.');
}
