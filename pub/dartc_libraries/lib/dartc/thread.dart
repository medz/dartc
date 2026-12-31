/// Waiting for other threads. This is an experiment: a later version may change
/// it.
library;

import 'package:dartc_libraries/dartc/memory.dart';
import 'package:dartc_libraries/system/word_waits.dart' as machine;

/// How threads sleep until another one has changed a word that they share.
///
/// These are for isolates that work on the same memory. A sleeping isolate takes
/// no messages, and `Isolate.kill` ends it only once it wakes. A library of
/// functions for C lets in one thread at a time, so a function there that waits
/// for a later call never returns. Build such a library with
/// `--isolate-per-thread`.
///
/// Both sides have to be in the same program or the same library, not one in
/// each. Handlers of signals cannot use them.
extension Waiting on Address {
  /// Sleeps while the word here is [expected], until another thread calls [wake].
  /// It can also return for no reason, so look at the word again in a loop.
  ///
  /// Whoever changes the word must change its low 32 bits, as Linux compares no
  /// others. Two mistakes that can sleep forever are a flag above them, and a
  /// swap of two addresses that are the same there.
  ///
  /// To fall asleep and wake takes about ten microseconds or more. Where the other
  /// thread is faster than that, look at the word some thousand times before.
  void waitInt64(int expected) => machine.waitForWord(value, expected);

  /// Wakes [count] threads that sleep in [waitInt64] for the word here, if there
  /// are so many. More may wake, and look again. Change the word before, with
  /// one of the operations for several threads.
  ///
  /// This does not read the word, so its memory may be gone already.
  void wake([int count = 1]) => machine.wakeWord(value, count);
}

/// A lock in a word of memory, which one thread at a time has.
///
/// The word at [place] is a multiple of eight and starts as zero:
///
/// ```dart
/// final lock = Mutex(Address.allocate(Mutex.bytes)..fill(Mutex.bytes));
/// ```
///
/// What a thread wrote before [unlock] is visible to the next one that has the
/// lock. A thread that locks twice waits forever. The lock does not go to who
/// has waited longest, and stays as it is if the isolate that has it ends.
/// Nobody checks that who unlocks had the lock.
extension type const Mutex(Address place) {
  static const bytes = 8;

  // The word is zero if nobody has the lock, one if somebody has it, and two if
  // others may sleep until it is free.

  /// Waits until this thread has the lock.
  void lock() {
    if (place.compareExchangeInt64(0, 1) != 0) _wait();
  }

  /// Whether this thread has the lock now, which it takes only if nobody has it.
  bool tryLock() => place.compareExchangeInt64(0, 1) == 0;

  /// Lets another thread have the lock. Its memory may go back right after, even
  /// before this returns.
  void unlock() {
    if (place.compareExchangeInt64(1, 0) != 1) {
      place.storeReleaseInt64(0);
      place.wake();
    }
  }

  void _wait() {
    // Others may sleep too, which this one does not know once it has the lock.
    while (true) {
      final found = place.compareExchangeInt64(0, 2);
      if (found == 0) return;
      if (found == 2 || place.compareExchangeInt64(1, 2) != 0) {
        place.waitInt64(2);
      }
    }
  }
}
