import 'package:dartc/memory.dart';

/// Whether threads can share a word. `test/programs_test.dart` runs this
/// without dartc as well.
const _shares = bool.fromEnvironment('dartc.library.memory');

/// A block that nothing here can know to be one.
final _block = Address.allocate(256);

void _numbers() {
  for (var i = 0; i < 9; i++) {
    final at = _block + 64 + i;
    for (final n in [
      0,
      1,
      -1,
      0x7f,
      0x80,
      0x7fff,
      0x8000,
      0x7fffffff,
      1 << 31,
    ]) {
      for (final number in [n, ~n, n << 32 ^ n, 1 << 63]) {
        _block.fill(256, 0xa5);
        at.int8 = number;
        assert(at.int8 == number.toSigned(8) && at.uint8 == number & 0xff);
        assert((at + 1).uint8 == 0xa5 && (at - 1).uint8 == 0xa5);
        at.uint16 = number;
        assert(at.int16 == number.toSigned(16) && at.uint16 == number & 0xffff);
        assert(at.uint8 == number & 0xff && (at + 2).uint8 == 0xa5);
        at.int32 = number;
        assert(at.int32 == number.toSigned(32));
        assert(at.uint32 == number & 0xffffffff && (at + 4).uint8 == 0xa5);
        at.int64 = number;
        assert(at.int64 == number && (at + 8).uint8 == 0xa5);
        assert((at + 4).int32 == number >> 32);
      }
    }
    for (final number in [0.0, -0.0, 0.1, 1e300, 5e-324, double.infinity]) {
      at.float64 = number;
      assert(
        at.float64 == number && at.float64.isNegative == number.isNegative,
      );
      at.float32 = number;
      assert(at.float32 == _rounded(number));
    }
    at.float64 = double.nan;
    assert(at.float64.isNaN);
  }
}

double _rounded(double number) => switch (number) {
  0.1 => 0.10000000149011612,
  1e300 => double.infinity,
  5e-324 => 0,
  _ => number,
};

void _blocks() {
  for (final count in [0, 1, 7, 8, 31, 32, 33, 100]) {
    for (final shift in [-9, -1, 0, 1, 9]) {
      for (var i = 0; i < 256; i++) {
        (_block + i).uint8 = i;
      }
      final to = _block + 64;
      to.copyFrom(to + shift, count);
      for (var i = 0; i < 256; i++) {
        final moved = i >= 64 && i < 64 + count;
        assert((_block + i).uint8 == (moved ? i + shift : i));
      }
      to.fill(count, 0x1ff);
      assert(count == 0 || (to + count - 1).uint8 == 0xff);
      assert((to - 1).uint8 == 63 && (to + count).uint8 == 64 + count);
      to.fill(count);
      assert(count == 0 || to.uint8 == 0);
    }
  }
  // One of a length that is known.
  (_block + 3).copyFrom(_block, 16);
  assert((_block + 18).uint8 == 15);
}

void _places() {
  final one = _block, two = _block + 8;
  assert(one < two && one <= two && one <= one && !(two < one));
  assert(two > one && two >= one && two >= two && !(one > two));
  assert(one.distanceTo(two) == 8 && two - 8 == one);
  assert(one != two && Address(one.value) == one && Address.zero.value == 0);
  final all = [
    for (final bytes in [0, 1, 24, 4096, 100000]) Address.allocate(bytes),
  ];
  assert(all.toSet().length == all.length);
  for (final at in all) {
    assert(at != Address.zero && at.value % 16 == 0);
    at.free();
  }
  Address.zero.free();
  for (final bytes in [-1, 1 << 62]) {
    assert(Address.tryAllocate(bytes) == Address.zero);
    try {
      Address.allocate(bytes);
      assert(false);
    } on OutOfMemoryError {
      // There is not so much.
    }
  }
}

void _shared() {
  final at = _block + 8;
  final tries = [
    () => at.storeReleaseInt64(-3),
    () {
      assert(at.loadAcquireInt64() == -3 && at.int64 == -3);
    },
    () {
      assert(at.compareExchangeInt64(4, 5) == -3 && at.int64 == -3);
    },
    () {
      assert(at.compareExchangeInt64(-3, 5) == -3 && at.int64 == 5);
    },
    () {
      assert(at.fetchAddInt64(-7) == 5 && at.int64 == -2);
    },
  ];
  for (final attempt in tries) {
    try {
      attempt();
      assert(_shares);
    } on UnsupportedError {
      assert(!_shares);
    }
  }
}

void _arenas() {
  for (var round = 0; round < 50; round++) {
    final arena = Arena.open();
    final pieces = <(Address, int)>[];
    var size = round;
    for (var i = 0; i < 2000; i++) {
      size = (size * 75 + 74) % 65537;
      // Mostly small ones, and some for a chunk of their own.
      final bytes = i % 100 == 0 ? size * 5 : size % 90;
      final at = arena.allocate(bytes);
      assert(at.value % 8 == 0);
      at.fill(bytes, i);
      pieces.add((at, bytes));
    }
    for (final (i, (at, bytes)) in pieces.indexed) {
      for (final k in [0, bytes ~/ 2, bytes - 1]) {
        assert(bytes == 0 || (at + k).uint8 == i & 0xff);
      }
    }
    for (final bytes in [-1, -8, 1 << 62, (1 << 63) - 1, 1 << 63]) {
      assert(arena.tryAllocate(bytes) == Address.zero);
      try {
        arena.allocate(bytes);
        assert(false);
      } on OutOfMemoryError {
        // It goes on as before.
      }
    }
    // To the last byte of the chunk, and one that begins the next.
    for (var i = 0; i < 40000; i++) {
      arena.allocate(8).int64 = i;
    }
    arena.close();
  }
  assert(Arena.tryOpen() != Arena.zero);
}

void main() {
  _numbers();
  _blocks();
  _places();
  _shared();
  _arenas();
  _block.free();
}
