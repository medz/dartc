import 'dart:ffi';

import 'dartc:memory';
import 'dartc:thread';

const _threads = 40, _rounds = 5000;

void _count(int at) {
  final place = Pointer<Int64>.fromAddress(at);
  final lock = Mutex(place), sum = place + 1;
  for (var i = 0; i < _rounds; i++) {
    lock.lock();
    sum.value += 1;
    lock.unlock();
  }
}

/// A thread of threads. Each waits for those that it started.
void _branch(int at) {
  final left = Pointer<Int64>.fromAddress(at);
  if (left.fetchAdd(-1) <= 0) return;
  final one = Thread.tryStart(_branch, at), other = Thread.start(_branch, at);
  if (one != Thread.zero) one.join();
  other.join();
}

/// Works out many parts that could each fail, and none does.
void _convert(int at) {
  final value = Pointer<Int64>.fromAddress(at);
  final by = value.value;
  var sum = 0;
  for (var i = 0; i < 40; i++) {
    sum += (1 << i) ~/ by + (i * 1.5).toInt() + i.clamp(3, by) + i % by;
  }
  value.value = sum;
}

void main() {
  final block = memory<Int64>(8)..clear(8);
  final all = [
    for (var i = 0; i < _threads; i++) Thread.start(_count, block.address),
  ];
  for (final thread in all.reversed) {
    thread.join();
  }
  print(block[1]);
  block.value = 50;
  Thread.start(_branch, block.address).join();
  print(block.value <= 0);

  void set(int at) {
    Pointer<Int64>.fromAddress(at).value += 7;
  }

  block.value = 0;
  for (var i = 0; i < 1000; i++) {
    Thread.start(set, block.address).join();
  }
  print(block.value);
  block.value = 7;
  Thread.start(_convert, block.address).join();
  final converted = block.value;
  // The same function still throws elsewhere.
  block.value = 7;
  _convert(block.address);
  print(converted == block.value);
  block.value = 0;
  try {
    _convert(block.address);
  } on UnsupportedError catch (_) {
    print('caught');
  }
  // What a thread wrote before is there, and nobody waits for it at the end.
  final turn = block + 2;
  Thread.start(_wait, turn.address);
  while (turn.loadAcquire() == 0) {}
  print('done');
}

void _wait(int at) {
  final turn = Pointer<Int64>.fromAddress(at)..storeRelease(1);
  while (true) {
    turn.wait(1);
  }
}
