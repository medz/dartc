import 'dart:ffi';
import 'dart:isolate';

import 'dartc:memory';
import 'dartc:thread';

const _workers = 4, _rounds = 100000;

/// Words that lie so far apart that all are in one place for those that wait on
/// the systems of Apple.
Pointer<Int64> _word(int block, int i) =>
    Pointer<Int64>.fromAddress(block) + 512 * i;

@heapless
void _count(int block) {
  final lock = Mutex(_word(block, 0)), sum = _word(block, 1);
  for (var i = 0; i < _rounds; i++) {
    lock.lock();
    sum.value += 1;
    sum[1] -= 1;
    lock.unlock();
    while (!lock.tryLock()) {}
    sum.value += 1;
    lock.unlock();
  }
}

@heapless
void _sleepUntil(Pointer<Int64> word, int number) {
  while (true) {
    final found = word.loadAcquire();
    if (found == number) return;
    word.wait(found);
  }
}

/// Two threads pass a number to and fro, and each sleeps until it has it.
@heapless
int _pass(int block, int me) {
  final turn = _word(block, 2), plain = _word(block, 3);
  for (var i = me; i < _rounds; i += 2) {
    _sleepUntil(turn, i);
    plain.value += i;
    turn.storeRelease(i + 1);
    turn.wake();
  }
  return plain.value;
}

/// Each sleeps for a word of its own. One wakes the next, which must not be lost
/// to another that waits in the same place.
@heapless
void _follow(int block, int me) {
  for (var i = 1; i <= _rounds ~/ 10; i++) {
    _sleepUntil(_word(block, 4 + me), i);
    final next = _word(block, 4 + (me + 1) % _workers);
    next.storeRelease(me + 1 == _workers ? i + 1 : i);
    next.wake();
  }
}

/// All sleep until the word changes, and then say so.
@heapless
void _start(int block) {
  _word(block, 9).fetchAdd(1);
  _word(block, 9).wake();
  _sleepUntil(_word(block, 8), 1);
}

/// Another thread can have given back the memory of a word that it was told.
@heapless
void _wakeWithoutMemory() {
  for (var i = 0; i < 100; i++) {
    final large = memory<Int64>(8 << 20)..value = 0;
    memory.free(large);
    large.wake();
    large.wake(1 << 40);
  }
}

Future<void> main() async {
  final all = memory<Int64>(512 * 10)..clear(512 * 10);
  final block = all.address;
  Future<void> everywhere(void Function(int) body) =>
      [for (var i = 0; i < _workers; i++) Isolate.run(() => body(i))].wait;

  await everywhere((_) => _count(block));
  print((_word(block, 1).value, _word(block, 1)[1]));

  final (_, sum) = await (
    Isolate.run(() => _pass(block, 0)),
    Isolate.run(() => _pass(block, 1)),
  ).wait;
  print(sum);

  _word(block, 4).value = 1;
  await everywhere((i) => _follow(block, i));
  print(_word(block, 4).value);

  final started = everywhere((_) => _start(block));
  final gate = _word(block, 8);
  _sleepUntil(_word(block, 9), _workers);
  gate.storeRelease(1);
  gate.wake(_workers);
  await started;

  final lock = Mutex(_word(block, 0));
  print((lock.tryLock(), lock.tryLock()));
  lock.unlock();
  print(lock.place.value);
  _wakeWithoutMemory();
  memory.free(all);
}
