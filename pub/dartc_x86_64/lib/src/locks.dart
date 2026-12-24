part of '../dartc_x86_64.dart';

/// The word locks of the entries of C.
extension on _Emitter {
  /// Whether ZF now tells whether the result is zero.
  bool _onLock(int d, WordOp op) {
    if (op case ReleaseLock32(:final address)) {
      _releaseLock(d, address);
      return false;
    }
    _takeLock(d, (op as TryLock32).address);
    return true;
  }

  /// CMPXCHG compares with EAX and leaves the word it found there. The
  /// allocator keeps EAX and EDX free as for a division, so EDX holds the
  /// replacement and ZF tells whether the lock was taken.
  void _takeLock(int d, ValueId address) {
    final base = _read(address, _tmp);
    a
      .._reg(0x31, _ax, _ax, wide: false)
      ..lea32(_dx, const Memory(_ax, offset: 1))
      ..compareExchange32(Memory(base), _dx);
    _copy(d, _ax);
  }

  /// XADD leaves the word it found.
  void _releaseLock(int d, ValueId address) {
    final base = _read(address, _tmp);
    a
      ..constant(_other, 0xffffffff)
      ..exchangeAdd32(Memory(base), _other)
      ..lea32(d, const Memory(_other, offset: -1));
  }

  /// A branch alone decrements in place. Gives when another waits.
  X64Condition _dropLock(ValueId address) {
    a.decrement32(_access(address, 0));
    return .notEqual;
  }

  /// Makes [value] the isolate and gives the one before it. Nothing reads
  /// the one that an entry leaves when it returns.
  void _swapIsolate(ValueId id, ValueId value) {
    final next = _read(value, _tmp);
    if (alloc.uses(id) == 0) return a.mov(_isolate, next);
    final place = alloc.locations[id];
    final old = place != null && place.isRegister && place.register != next
        ? place.register
        : _other;
    a
      ..mov(old, _isolate)
      ..mov(_isolate, next);
    _write(id, old);
  }
}
