part of '../memory.dart';

/// What several threads can do with one number at the same time. Its address is
/// a multiple of eight.
///
/// Without these another thread may see what one writes half done, late, in
/// another order or never.
extension AtomicInt64 on Pointer<Int64> {
  /// The number here. If a thread wrote that with [storeRelease] or one of those
  /// below, all that it wrote before is visible from now on.
  int loadAcquire() => machine.loadShared(address);

  /// Writes a number for [loadAcquire]. That of another number may still come
  /// before this in the same thread. Where that matters, as where two threads
  /// each write one number and then look at that of the other, write with
  /// [exchange].
  void storeRelease(int number) => machine.storeShared(address, number);

  /// Writes [number] if the one here is [expected], in one step, and gives what
  /// it was. All threads see all these steps in one order, in which a later
  /// [loadAcquire] stays after this. Without a write this only reads.
  int compareExchange(int expected, int number) =>
      machine.compareExchange(address, expected, number);

  /// Writes [number] in one step, as [compareExchange], and gives what was here.
  int exchange(int number) => _update(0, 0, number);

  /// Adds [number] in one step, as [compareExchange], and gives what was here.
  int fetchAdd(int number) => _update(-1, number, 0);

  /// Keeps the bits that [mask] has, in one step as [compareExchange], and gives
  /// what was here.
  int fetchAnd(int mask) => _update(mask, 0, 0);

  /// Sets the bits that [mask] has, in one step as [compareExchange], and gives
  /// what was here.
  int fetchOr(int mask) => _update(-1, 0, mask);

  int _update(int kept, int added, int set) {
    var old = machine.loadShared(address);
    while (true) {
      final found = machine.compareExchange(
        address,
        old,
        (old & kept) + added | set,
      );
      if (found == old) return old;
      old = found;
    }
  }
}
