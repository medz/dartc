import 'dart:ffi';

import 'dartc:memory';

/// Bytes that nothing here can know.
final _block = memory<Uint8>(256);

void _numbers() {
  final slices = Slice(_block + 64, 24);
  final int8s = Slice(_block.cast<Int8>(), 8);
  final int16s = Slice(_block.cast<Int16>(), 8);
  final uint16s = Slice(_block.cast<Uint16>(), 8);
  final int32s = Slice(_block.cast<Int32>(), 8);
  final uint32s = Slice(_block.cast<Uint32>(), 8);
  final int64s = Slice(_block.cast<Int64>(), 8);
  final uint64s = Slice(_block.cast<Uint64>(), 8);
  for (final n in [0, 1, -1, 0x7f, 0x80, 0x7fff, 0x8000, 1 << 31, 1 << 63]) {
    for (final number in [n, ~n, n << 32 ^ n]) {
      int8s[1] = number;
      assert(int8s[1] == number.toSigned(8) && _block[1] == number & 0xff);
      int16s[1] = number;
      assert(int16s[1] == number.toSigned(16));
      assert(uint16s[1] == number.toUnsigned(16));
      uint32s[1] = number;
      assert(int32s[1] == number.toSigned(32));
      assert(uint32s[1] == number.toUnsigned(32));
      uint64s[1] = number;
      assert(int64s[1] == number && uint64s[1] == number);
      assert(int32s[3] == number >> 32);
    }
  }
  final floats = Slice(_block.cast<Float>(), 4);
  final doubles = Slice(_block.cast<Double>(), 4);
  for (final number in [0.0, 1.5, double.infinity]) {
    floats[0] = number;
    doubles[1] = number;
    assert(floats[0] == number && doubles[1] == number);
  }
  floats[1] = 0.1;
  assert(floats[1] == 0.10000000149011612);
  final bools = Slice(_block.cast<Bool>(), 4);
  bools[3] = true;
  assert(bools[3] && _block[3] == 1);
  final pointers = Slice(_block.cast<Pointer<Uint8>>(), 4);
  pointers[2] = _block;
  assert(pointers[2] == _block && int64s[2] == _block.address);
  final pairs = Slice(_block.cast<_Pair>(), 4);
  pairs[1].second = 7;
  assert(pairs[1].second == 7 && int32s[3] == 7);
  final either = Slice(_block.cast<_Either>(), 4);
  either[3].real = 1;
  assert(either[3].whole == 0x3f800000);
  assert(_throws<IndexError>(() => pairs[4]));
  assert(_throws<IndexError>(() => either[-1]));
  assert(slices.start == _block + 64 && slices.length == 24);
}

final class _Pair extends Struct {
  @Int32()
  external int first;
  @Int32()
  external int second;
}

final class _Either extends Union {
  @Int32()
  external int whole;
  @Float()
  external double real;
}

bool _throws<E extends Object>(Object? Function() run) {
  try {
    run();
    return false;
  } on E {
    return true;
  }
}

void _blocks() {
  for (final count in [0, 1, 7, 8, 31, 32, 33, 100]) {
    for (final shift in [-9, -1, 0, 1, 9]) {
      for (var i = 0; i < 256; i++) {
        _block[i] = i;
      }
      final to = Slice(_block + 64, count);
      to.copyFrom(Slice(_block + 64 + shift, count));
      for (var i = 0; i < 256; i++) {
        final moved = i >= 64 && i < 64 + count;
        assert(_block[i] == (moved ? i + shift : i));
      }
      to.clear();
      assert(_block[63] == 63 && _block[64 + count] == 64 + count);
      for (var i = 0; i < count; i++) {
        assert(to[i] == 0);
      }
    }
  }
}

void _slices() {
  final all = Slice(_block.cast<Int32>(), 10);
  for (var i = 0; i < 10; i++) {
    all[i] = i;
  }
  final part = all.range(3, 7), rest = part.range(1);
  assert(part.length == 4 && part[0] == 3 && part[3] == 6);
  assert(rest.length == 3 && rest[0] == 4);
  assert(all.range(10).length == 0 && all.range(0) == all);
  for (final run in [
    () => part.range(5),
    () => part.range(0, 5),
    () => part.range(-1),
    () => part.range(3, 2),
  ]) {
    assert(_throws<RangeError>(run));
  }
  for (final index in [-1, 4, 1 << 62, 1 << 63]) {
    assert(_throws<IndexError>(() => part[index]));
    assert(_throws<IndexError>(() => part[index] = 1));
  }
  assert(_throws<RangeError>(() => rest.copyFrom(part)));
  // A shorter one leaves what comes after.
  part.copyFrom(all.range(8));
  assert(part[0] == 8 && part[1] == 9 && part[2] == 5);
  (_block.cast<Int32>() + 3).clear();
  assert(part[0] == 0 && part[1] == 9);
}

void _pieces() {
  final all = [
    for (final count in [0, 1, 24, 4096]) memory<Int32>(count),
  ];
  assert(all.toSet().length == all.length);
  for (final at in all) {
    assert(at != nullptr && at.address % 16 == 0);
    memory.free(at);
  }
  memory.free(nullptr);
  for (final count in [-1, 1 << 47, 1 << 62, 1 << 63]) {
    assert(memory.tryAllocate<Int32>(count) == nullptr);
  }
  for (final count in [-1, 1 << 60]) {
    assert(_throws<ArgumentError>(() => memory<Int32>(count)));
  }
  assert(_throws<ArgumentError>(() => memory.allocate(8, alignment: 32)));
  final Allocator any = memory;
  any.free(any.allocate<Int64>(8, alignment: 16)..value = 1);
}

void _shared() {
  final at = _block.cast<Int64>() + 1;
  at.storeRelease(-3);
  assert(at.loadAcquire() == -3 && at.value == -3);
  assert(at.compareExchange(4, 5) == -3 && at.value == -3);
  assert(at.compareExchange(-3, 5) == -3 && at.value == 5);
  assert(at.fetchAdd(-7) == 5 && at.value == -2);
  assert(at.exchange(0xff) == -2 && at.value == 0xff);
  assert(at.fetchAnd(~0xf) == 0xff && at.value == 0xf0);
  assert(at.fetchOr(0x10f) == 0xf0 && at.value == 0x1ff);
}

void _arenas() {
  for (var round = 0; round < 50; round++) {
    final arena = Arena.open();
    final pieces = <Slice<Uint8>>[];
    var size = round;
    for (var i = 0; i < 2000; i++) {
      size = (size * 75 + 74) % 65537;
      // Mostly small ones, and some for a chunk of their own.
      final bytes = i % 100 == 0 ? size * 5 : size % 90;
      final piece = Slice(arena<Uint8>(bytes), bytes);
      assert(piece.start.address % 8 == 0);
      for (var k = 0; k < bytes; k++) {
        piece[k] = i;
      }
      pieces.add(piece);
    }
    for (final (i, piece) in pieces.indexed) {
      for (var k = 0; k < piece.length; k += 7) {
        assert(piece[k] == i & 0xff);
      }
    }
    for (final count in [-1, -8, 1 << 47, 1 << 62, (1 << 63) - 1, 1 << 63]) {
      assert(arena.tryAllocate<Int64>(count) == nullptr);
      // It goes on as before.
      assert(_throws<ArgumentError>(() => arena<Int64>(count)));
    }
    // To the last byte of the chunk, and one that begins the next.
    for (var i = 0; i < 40000; i++) {
      arena<Int64>().value = i;
    }
    arena.close();
  }
}

/// One that has only the memory it was given, wherever that starts.
void _rooms() {
  for (var shift = 0; shift < 8; shift++) {
    for (final length in [0, 8, 31, 40, 100]) {
      final room = Slice(_block + shift, length);
      _block.clear(256);
      if (length < 40) {
        // Less than what it keeps for itself.
        if (length < 32) assert(_throws<ArgumentError>(() => Arena.over(room)));
        continue;
      }
      final arena = Arena.over(room);
      var taken = 0;
      while (true) {
        final at = arena.tryAllocate<Int64>();
        if (at == nullptr) break;
        assert(at.address >= room.start.address);
        assert(at.address + 8 <= room.start.address + length);
        at.value = -1;
        taken++;
      }
      assert(taken >= (length - 40) ~/ 8);
      assert(_block[shift + length] == 0);
      assert(arena.allocator.allocate<Uint8>(0) != nullptr);
      assert(_throws<ArgumentError>(() => arena.allocator<Uint8>(9)));
      arena.close();
    }
  }
}

void main() {
  _numbers();
  _blocks();
  _slices();
  _pieces();
  _shared();
  _arenas();
  _rooms();
  memory.free(_block);
}
