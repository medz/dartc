/// How `dartc:thread` has a thread wait for a word. Few programs do, so this is
/// no part of `system.dart`.
library;

import 'dart:ffi';
import 'dart:math' show min;

import 'package:dartc_libraries/primitives.dart';

/// Sleeps while the word at [address] is [expected], until [wakeWord]. It can
/// also return for no reason. Linux compares only the low 32 bits as it falls
/// asleep.
void waitForWord(int address, int expected) {
  if (loadShared(address) != expected) return;
  if (isWindows) return _waitOnWindows(address, expected);
  if (isDarwin) return _waitAtPlace(address, expected);
  systemCall(_waitCall, address, _waitPrivately, expected);
}

/// Wakes [count] threads or more that sleep in [waitForWord]. It reads nothing
/// at [address], whose memory another thread can have given back.
void wakeWord(int address, int count) {
  if (isWindows) {
    return count == 1 ? _wakeOnWindows(address) : _wakeAllOnWindows(address);
  }
  if (isDarwin) return _wakePlace(address);
  // The kernel takes the low half as a number with a sign.
  systemCall(_waitCall, address, _wakePrivately, min(count, 0x7fffffff));
}

/// The number of `futex`.
int get _waitCall => isArm64 ? 98 : 202;

// `FUTEX_WAIT`, `FUTEX_WAKE` and `FUTEX_PRIVATE_FLAG`.
const _waitPrivately = 0 | 128, _wakePrivately = 1 | 128;

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, Uint32)>(
  symbol: 'WaitOnAddress',
  isLeaf: true,
)
external int _waitOnAddress(int address, int expected, int bytes, int time);

@Native<Void Function(IntPtr)>(symbol: 'WakeByAddressSingle', isLeaf: true)
external void _wakeOnWindows(int address);

@Native<Void Function(IntPtr)>(symbol: 'WakeByAddressAll', isLeaf: true)
external void _wakeAllOnWindows(int address);

/// The system wants the address of what is expected. Without memory for that
/// this returns, and the caller looks again.
void _waitOnWindows(int address, int expected) {
  final place = allocateMemory(8);
  if (place == 0) return;
  store64(place, expected);
  _waitOnAddress(address, place, 8, 0xffffffff);
  freeMemory(place);
}

// The systems of Apple can wait for a word only from macOS 14.4 and iOS 17.4 on.
// Before, all words that share one of these places wait together. Each has a
// mutex and a condition, which start as `<pthread.h>` says.
const _places = 64, _placeBytes = 128, _condition = 64;
const _newMutex = 0x32aaaba7, _newCondition = 0x3cb0b1bb;

@Native<Int Function(IntPtr)>(symbol: 'pthread_mutex_lock', isLeaf: true)
external int _lockMutex(int mutex);

@Native<Int Function(IntPtr)>(symbol: 'pthread_mutex_unlock', isLeaf: true)
external int _unlockMutex(int mutex);

@Native<Int Function(IntPtr, IntPtr)>(symbol: 'pthread_cond_wait', isLeaf: true)
external int _waitForCondition(int condition, int mutex);

@Native<Int Function(IntPtr)>(symbol: 'pthread_cond_broadcast', isLeaf: true)
external int _tellCondition(int condition);

/// The place for [address], locked. Words of one line of the processor share it.
int _lockPlace(int address) {
  final place = waitPlaces() + (address >> 6 & _places - 1) * _placeBytes;
  if (loadShared(place) == 0) {
    // Neither is zero again once it is in use, so each starts only once.
    compareExchange(place + _condition, 0, _newCondition);
    compareExchange(place, 0, _newMutex);
  }
  _lockMutex(place);
  return place;
}

void _waitAtPlace(int address, int expected) {
  final place = _lockPlace(address);
  // Who changes the word locks the place before it wakes anyone.
  if (loadShared(address) == expected) {
    _waitForCondition(place + _condition, place);
  }
  _unlockMutex(place);
}

/// Wakes all, since the first can wait for another word.
void _wakePlace(int address) {
  final place = _lockPlace(address);
  _tellCondition(place + _condition);
  _unlockMutex(place);
}
