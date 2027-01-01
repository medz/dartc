import 'dartc:memory';
import 'dartc:thread';

const _threads = 40, _rounds = 5000;

void _count(int at) {
  final lock = Mutex(Address(at)), sum = Address(at) + 8;
  for (var i = 0; i < _rounds; i++) {
    lock.lock();
    sum.int64 += 1;
    lock.unlock();
  }
}

/// A thread of threads. Each waits for those that it started.
void _branch(int at) {
  final left = Address(at);
  if (left.fetchAddInt64(-1) <= 0) return;
  final one = Thread.tryStart(_branch, at), other = Thread.start(_branch, at);
  if (one != Thread.zero) one.join();
  other.join();
}

/// Works out many parts that could each fail, and none does.
void _convert(int at) {
  final value = Address(at);
  final by = value.int64;
  var sum = 0;
  for (var i = 0; i < 40; i++) {
    sum += (1 << i) ~/ by + (i * 1.5).toInt() + i.clamp(3, by) + i % by;
  }
  value.int64 = sum;
}

void main() {
  final block = Address.allocate(64)..fill(64);
  final all = [
    for (var i = 0; i < _threads; i++) Thread.start(_count, block.value),
  ];
  for (final thread in all.reversed) {
    thread.join();
  }
  print((block + 8).int64);
  block.int64 = 50;
  Thread.start(_branch, block.value).join();
  print(block.int64 <= 0);

  void set(int at) {
    Address(at).int64 += 7;
  }

  block.int64 = 0;
  for (var i = 0; i < 1000; i++) {
    Thread.start(set, block.value).join();
  }
  print(block.int64);
  block.int64 = 7;
  Thread.start(_convert, block.value).join();
  final converted = block.int64;
  // The same function still throws elsewhere.
  block.int64 = 7;
  _convert(block.value);
  print(converted == block.int64);
  block.int64 = 0;
  try {
    _convert(block.value);
  } on UnsupportedError catch (_) {
    print('caught');
  }
  // What a thread wrote before is there, and nobody waits for it at the end.
  final turn = block + 16;
  Thread.start(_wait, turn.value);
  while (turn.loadAcquireInt64() == 0) {}
  print('done');
}

void _wait(int at) {
  final turn = Address(at)..storeReleaseInt64(1);
  while (true) {
    turn.waitInt64(1);
  }
}
