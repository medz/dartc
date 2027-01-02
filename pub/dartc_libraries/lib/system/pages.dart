/// Pages of memory from the system. None of this needs the heap, a variable, a
/// lock or memory of C, so that the handler of a signal can call it. Like the
/// kernel, each function gives the negated error if the system refuses.
library;

import 'dart:ffi';

import 'package:dartc_libraries/dartc/memory.dart' show stack;
import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/linux_calls.dart';

/// What every address and length is a multiple of. A kernel for ARM64 can have
/// pages of 4, 16 or 64 KiB, and this fits all of them.
int get pageBytes => !isArm64 || isWindows
    ? 1 << 12
    : isDarwin
    ? 1 << 14
    : 1 << 16;

/// What a program may do with a page, as `mmap` has it.
const noAccess = 0, readAccess = 1, writeAccess = 1 | 2;

/// The address of [bytes] that hold zeros.
int mapPages(int bytes, int access) {
  if (isWindows) {
    final kind = access == noAccess ? _reserve : _reserve | _commit;
    final at = _allocate(0, bytes, kind, _windowsAccess(access));
    return at == 0 ? -_lastError() : at;
  }
  // What the kernel gives starts at one of its own pages, which can be smaller.
  final room = isArm64 && !isDarwin ? bytes + pageBytes : bytes;
  final from = _map(0, room, access, _private | _anonymous);
  if (room == bytes || from < 0 && from >= _lowestError) return from;
  // If the kernel refuses to cut, what is around stays, and nobody touches it.
  final at = from + pageBytes - 1 & -pageBytes;
  if (at != from) unmapPages(from, at - from);
  unmapPages(at + bytes, from + pageBytes - at);
  return at;
}

/// Lets the program do [access] with the pages, which hold what they held.
int protectPages(int at, int bytes, int access) {
  if (isWindows) return _protectOnWindows(at, bytes, access);
  return isDarwin
      ? _checked(_mprotect(at, bytes, access))
      : systemCall(Sys.mprotect, at, bytes, access);
}

/// Has the pages take no memory. They hold zeros again, with [access].
int discardPages(int at, int bytes, int access) {
  if (isWindows) {
    final freed = _outcome(_free(at, bytes, _decommit));
    return freed < 0 || access == noAccess
        ? freed
        : _outcome(_allocate(at, bytes, _commit, _windowsAccess(access)));
  }
  if (isDarwin) {
    // No advice to this kernel promises zeros.
    final mapped = _map(at, bytes, access, _private | _anonymous | _fixed);
    return mapped < 0 ? mapped : 0;
  }
  const notNeeded = 4;
  final advised = systemCall(Sys.madvise, at, bytes, notNeeded);
  return advised < 0 ? advised : protectPages(at, bytes, access);
}

/// Gives back what [mapPages] gave. Windows takes all of it only.
int unmapPages(int at, int bytes) => isWindows
    ? _outcome(_free(at, 0, _release))
    : isDarwin
    ? _checked(_munmap(at, bytes))
    : systemCall(Sys.munmap, at, bytes);

const _lowestError = -4095;

// Flags of `mmap`.
const _private = 2, _fixed = 0x10;
int get _anonymous => isDarwin ? 0x1000 : 0x20;

int _map(int at, int bytes, int access, int flags) => isDarwin
    ? _checked(_mmap(at, bytes, access, flags, -1, 0))
    : systemCall(Sys.mmap, at, bytes, access, flags, -1, 0);

/// The outcome of a function of macOS that gave [result].
int _checked(int result) => result == -1 ? -loadInt32(_errorPlace()) : result;

@Native<IntPtr Function(IntPtr, Size, Int, Int, Int, Int64)>(
  symbol: 'mmap',
  isLeaf: true,
)
external int _mmap(int at, int size, int access, int flags, int file, int from);

@Native<Int Function(IntPtr, Size)>(symbol: 'munmap', isLeaf: true)
external int _munmap(int at, int size);

@Native<Int Function(IntPtr, Size, Int)>(symbol: 'mprotect', isLeaf: true)
external int _mprotect(int at, int size, int access);

@Native<IntPtr Function()>(symbol: '__error', isLeaf: true)
external int _errorPlace();

// What `VirtualAlloc` and `VirtualFree` do. A reserved page has an address, and
// a committed one also has memory that counts for the whole system.
const _commit = 0x1000, _reserve = 0x2000;
const _decommit = 0x4000, _release = 0x8000;

int _windowsAccess(int access) => switch (access) {
  noAccess => 1,
  readAccess => 2,
  _ => 4,
};

/// The outcome of a function of Windows that gives zero if it fails.
int _outcome(int result) => result == 0 ? -_lastError() : 0;

/// Only committed pages have an access to change. Those that are to get one are
/// committed first, which changes nothing where they were. To take it away must
/// not commit any.
int _protectOnWindows(int at, int bytes, int access) {
  final before = stack<Uint32>().address;
  final rights = _windowsAccess(access);
  if (access != noAccess) {
    final committed = _outcome(_allocate(at, bytes, _commit, rights));
    return committed < 0
        ? committed
        : _outcome(_protect(at, bytes, rights, before));
  }
  // MEMORY_BASIC_INFORMATION of `winnt.h`.
  const size = 48, lengthPlace = 24, statePlace = 32;
  final region = stack<Int64>(size ~/ 8).address, end = at + bytes;
  for (var from = at; from < end;) {
    if (_query(from, region, size) == 0) return -_lastError();
    final next = from + loadInt64(region + lengthPlace);
    final to = next < end ? next : end;
    if (loadInt32(region + statePlace) == _commit &&
        _protect(from, to - from, rights, before) == 0) {
      return -_lastError();
    }
    from = to;
  }
  return 0;
}

@Native<IntPtr Function(IntPtr, IntPtr, Uint32, Uint32)>(
  symbol: 'VirtualAlloc',
  isLeaf: true,
)
external int _allocate(int at, int bytes, int kind, int access);

@Native<Int32 Function(IntPtr, IntPtr, Uint32)>(
  symbol: 'VirtualFree',
  isLeaf: true,
)
external int _free(int at, int bytes, int kind);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, IntPtr)>(
  symbol: 'VirtualProtect',
  isLeaf: true,
)
external int _protect(int at, int bytes, int access, int before);

@Native<IntPtr Function(IntPtr, IntPtr, IntPtr)>(
  symbol: 'VirtualQuery',
  isLeaf: true,
)
external int _query(int at, int to, int bytes);

@Native<Uint32 Function()>(symbol: 'GetLastError', isLeaf: true)
external int _lastError();
