import 'dart:ffi';
import 'dart:isolate';

import 'dartc:memory';

final class Shared extends Struct {
  @Int32()
  external int up;
  @Int32()
  external int down;
  external Pointer<Shared> next;
}

@Static(4)
external Pointer<Int64> get words;

const _numbers = [
  ...[0, 1, -1, 0x7f, 0x80, 0xffff, 0x12345678, 1 << 31, 1 << 63],
  0x0123456789abcdef,
];

/// What each width writes and reads, and the words around that.
List<int> accesses(int number) {
  words[0] = words[1] = 0x5555555555555555;
  final whole = words + 1;
  final bytes = whole.cast<Uint8>(), halves = whole.cast<Uint16>();
  final low = whole.cast<Uint32>();
  return [
    (bytes..volatile = number).volatile,
    bytes.cast<Int8>().volatile,
    words[1],
    (halves..volatile = number).volatile,
    halves.cast<Int16>().volatile,
    words[1],
    (low..volatile = number).volatile,
    low.cast<Int32>().volatile,
    words[1],
    (whole..volatile = number).volatile,
    words[0],
  ];
}

/// Each step on the upper half of a word. The other stays.
List<int> steps(int number) {
  words[1] = number;
  final half = (words + 1).cast<Int32>() + 1;
  return [
    (half..storeRelease(number)).loadAcquire(),
    half.fetchAdd(5),
    half.exchange(number),
    half.fetchAnd(0xff),
    half.fetchOr(0x80000000),
    half.compareExchange(3, 4),
    half.compareExchange(half.value, 77),
    half.value,
    (half - 1).value,
  ];
}

/// Both halves of a word, and a pointer, change at the same time.
void count() {
  final shared = words.cast<Shared>().ref;
  final next = addressOf<Pointer<Shared>>(shared.next);
  for (var i = 0; i < 50000; i++) {
    addressOf<Int32>(shared.up).fetchAdd(3);
    addressOf<Int32>(shared.down).fetchAdd(-1);
    while (true) {
      final old = next.loadAcquire();
      if (next.compareExchange(old, old + 1) == old) break;
    }
  }
}

Future<void> main() async {
  for (final number in _numbers) {
    print(accesses(number));
    print(steps(number));
  }
  words[0] = words[1] = 0;
  await [for (var i = 0; i < 4; i++) Isolate.run(count)].wait;
  final it = words.cast<Shared>().ref, next = words.cast<Pointer<Shared>>() + 1;
  print([it.up, it.down, it.next.address]);
  print(next.exchange(nullptr).address == 4 * 50000 * 16);
  print((next..storeRelease(words.cast())).loadAcquire() == words);
}
