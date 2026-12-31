import 'dart:isolate';

import 'dartc:memory';

const _workers = 4, _rounds = 20000;

/// Words that lie so far apart that no two are in one line.
Address _word(int block, int i) => Address(block) + 128 * i;

/// Counts with one step, and with a lock around two.
void _count(int block) {
  final sum = _word(block, 0), lock = _word(block, 1), plain = _word(block, 2);
  for (var i = 0; i < _rounds; i++) {
    sum.fetchAddInt64(3);
    while (lock.compareExchangeInt64(0, 1) != 0) {}
    plain.int64 += 1;
    (plain + 8).int64 -= 1;
    lock.storeReleaseInt64(0);
  }
}

/// Two threads pass a number to and fro. Each writes seven words before it tells.
int _pass(int block, int me) {
  final turn = _word(block, 3), words = _word(block, 4);
  var wrong = 0;
  for (var i = me; i < _rounds; i += 2) {
    while (turn.loadAcquireInt64() != i) {}
    for (var k = 0; k < 7; k++) {
      if ((words + 8 * k).int64 != i * k) wrong++;
      (words + 8 * k).int64 = (i + 1) * k;
    }
    turn.storeReleaseInt64(i + 1);
  }
  return wrong;
}

/// Each of two writes its own word and then looks at that of the other. One of
/// them has to see what the other wrote.
int _look(int block, int me) {
  final mine = _word(block, 5 + me), other = _word(block, 6 - me);
  final ready = _word(block, 7), seen = _word(block, 8 + me);
  final theirs = _word(block, 9 - me);
  var wrong = 0;
  for (var i = 1; i <= _rounds; i++) {
    ready.fetchAddInt64(1);
    while (ready.loadAcquireInt64() < 4 * i - 2) {}
    mine.fetchAddInt64(1);
    seen.int64 = other.loadAcquireInt64();
    ready.fetchAddInt64(1);
    while (ready.loadAcquireInt64() < 4 * i) {}
    if (seen.int64 < i && theirs.int64 < i) wrong++;
  }
  return wrong;
}

Future<void> main() async {
  final all = Address.allocate(128 * 12)..fill(128 * 12);
  final block = all.value;
  await [for (var i = 0; i < _workers; i++) Isolate.run(() => _count(block))]
      .wait;
  final plain = _word(block, 2);
  print((_word(block, 0).int64, plain.int64, (plain + 8).int64));
  print(
    await [
      for (final me in [0, 1]) Isolate.run(() => _pass(block, me)),
    ].wait,
  );
  print(
    await [
      for (final me in [0, 1]) Isolate.run(() => _look(block, me)),
    ].wait,
  );
  // What one isolate wrote is there for who gets the address, who gives it back.
  final given = await Isolate.run(() {
    final at = Address.allocate(1 << 20)..fill(1 << 20, 7);
    return at.value;
  });
  final at = Address(given);
  print((at.uint8, (at + (1 << 20) - 8).int64 == 0x0707070707070707));
  at.free();
  final arena = await Isolate.run(() {
    final arena = Arena.open();
    arena.allocate(8).int64 = 5;
    return arena;
  });
  await Isolate.run(() => arena.allocate(1 << 20).int64 = 6);
  arena.close();
  all.free();
}
