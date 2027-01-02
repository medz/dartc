import 'dart:ffi';
import 'dart:isolate';

import 'dartc:memory';

const _workers = 4, _rounds = 20000;

/// Words that lie so far apart that no two are in one line.
Pointer<Int64> _word(int block, int i) =>
    Pointer<Int64>.fromAddress(block) + 16 * i;

/// Counts with one step, and with a lock around two.
void _count(int block) {
  final sum = _word(block, 0), lock = _word(block, 1), plain = _word(block, 2);
  for (var i = 0; i < _rounds; i++) {
    sum.fetchAdd(3);
    while (lock.compareExchange(0, 1) != 0) {}
    plain.value += 1;
    plain[1] -= 1;
    lock.storeRelease(0);
  }
}

/// Two threads pass a number to and fro. Each writes seven words before it tells.
int _pass(int block, int me) {
  final turn = _word(block, 3), words = _word(block, 4);
  var wrong = 0;
  for (var i = me; i < _rounds; i += 2) {
    while (turn.loadAcquire() != i) {}
    for (var k = 0; k < 7; k++) {
      if (words[k] != i * k) wrong++;
      words[k] = (i + 1) * k;
    }
    turn.storeRelease(i + 1);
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
    ready.fetchAdd(1);
    while (ready.loadAcquire() < 4 * i - 2) {}
    mine.fetchAdd(1);
    seen.value = other.loadAcquire();
    ready.fetchAdd(1);
    while (ready.loadAcquire() < 4 * i) {}
    if (seen.value < i && theirs.value < i) wrong++;
  }
  return wrong;
}

Future<void> main() async {
  final all = memory<Int64>(16 * 12)..clear(16 * 12);
  final block = all.address;
  await [for (var i = 0; i < _workers; i++) Isolate.run(() => _count(block))]
      .wait;
  final plain = _word(block, 2);
  print((_word(block, 0).value, plain.value, plain[1]));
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
    final at = memory<Uint64>(1 << 17);
    for (var i = 0; i < 1 << 17; i++) {
      at[i] = i * i;
    }
    return at.address;
  });
  final at = Pointer<Uint64>.fromAddress(given);
  print((at[7], at[(1 << 17) - 1] == ((1 << 17) - 1) * ((1 << 17) - 1)));
  memory.free(at);
  memory.free(all);
}
