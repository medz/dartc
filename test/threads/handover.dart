import 'dart:ffi';
import 'dart:typed_data';

import 'dartc:memory';
import 'dartc:thread';

const _rounds = 2000;

/// Writes the number of the round to each word when it has the turn, which is
/// before them, and gives that back.
void _write(int at) {
  final turn = Address(at), words = turn + 64;
  for (var round = 1; round <= _rounds; round++) {
    while (turn.loadAcquireInt64() != 1) {}
    for (var i = 0; i < 64; i += 8) {
      (words + i).int64 = round;
    }
    turn.storeReleaseInt64(0);
  }
}

/// Lets the thread write once.
void _pass(Address turn) {
  turn.storeReleaseInt64(1);
  while (turn.loadAcquireInt64() != 0) {}
}

/// Does the same with an operation that also writes.
void _exchange(Address turn) {
  turn.storeReleaseInt64(1);
  while (turn.compareExchangeInt64(0, 0) != 0) {}
}

/// Tells how often [read] did not give the number of the round before and after
/// the thread had its turn.
void _check(
  String name,
  Address turn,
  int Function(int round) read, {
  int mask = -1,
}) {
  turn.fill(128);
  final thread = Thread.start(_write, turn.value);
  var wrong = 0;
  for (var round = 1; round <= _rounds; round++) {
    if (read(round) != round & mask) wrong++;
  }
  thread.join();
  print('$name $wrong');
}

/// What another thread wrote is there after the word that hands it over, however
/// the memory is read. Each of these reads the same place right before.
void main() {
  final turn = Address.allocate(128), words = turn + 64;
  final bytes = Pointer<Uint8>.fromAddress(words.value).asTypedList(64);
  final data = ByteData.sublistView(bytes);
  final int64s = bytes.buffer.asInt64List(bytes.offsetInBytes, 8);
  final int32s = bytes.buffer.asInt32List(bytes.offsetInBytes, 16);
  final doubles = bytes.buffer.asFloat64List(bytes.offsetInBytes, 8);
  final pairs = bytes.buffer.asFloat64x2List(bytes.offsetInBytes, 4);
  _check('bytes', turn, mask: 255, (_) {
    final before = bytes[0];
    _pass(turn);
    return bytes[0] == before ? -1 : bytes[0];
  });
  _check('words', turn, (_) {
    final before = int64s[0];
    _pass(turn);
    return int64s[0] == before ? -1 : int64s[0];
  });
  _check('half words', turn, (_) {
    final before = int32s[2];
    _exchange(turn);
    return int32s[2] == before ? -1 : int32s[2];
  });
  _check('doubles', turn, (round) {
    final before = doubles[1];
    _exchange(turn);
    return doubles[1] == before ? -1 : round;
  });
  _check('pairs', turn, (round) {
    final before = pairs[0].x;
    _pass(turn);
    return pairs[0].x == before ? -1 : round;
  });
  _check('data', turn, (_) {
    final before = data.getInt64(0, Endian.little);
    _pass(turn);
    final after = data.getInt64(0, Endian.little);
    return after == before ? -1 : after;
  });
  _check('addresses', turn, (_) {
    final before = words.int64;
    _pass(turn);
    return words.int64 == before ? -1 : words.int64;
  });
  _check('sums', turn, mask: 255, (_) {
    _pass(turn);
    var sum = 0;
    for (var i = 0; i < 8; i++) {
      sum += bytes[i * 8];
    }
    return sum ~/ 8;
  });
  // Neither of two equal writes around the turn is left out.
  _check('writes', turn, (round) {
    bytes[3] = 77;
    _pass(turn);
    bytes[3] = 77;
    return words.int64 == (round & ~0xff000000 | 77 << 24) ? round : -1;
  });
  turn.free();
}
