import 'dart:ffi';
import 'dart:isolate';

import 'dartc:memory';

final class Counts extends Struct {
  @Array(256)
  external Array<Int32> of;
}

final class Inner extends Struct {
  @Int16()
  external int whole;
  @Float()
  external double real;
}

final class Shared extends Struct {
  @Int32()
  external int users;
  @Int64()
  external int total;
  external Pointer<Shared> next;
  external Inner inner;
  @Array(2, 3)
  external Array<Array<Int16>> grid;
}

@Static(1 << 16)
external Pointer<Uint8> get buffer;

@Static(4)
external Pointer<Int64> get numbers;

abstract final class Other {
  @Static(2)
  external static Pointer<Int64> get numbers;
}

@heapless
int mostFrequent(Slice<Uint8> bytes) {
  final counts = stack<Counts>()..clear();
  for (var i = 0; i < bytes.length; i++) {
    counts.ref.of[bytes[i]]++;
  }
  var best = 0;
  for (var i = 1; i < 256; i++) {
    if (counts.ref.of[i] > counts.ref.of[best]) best = i;
  }
  return best;
}

@heapless
void change(Pointer<Shared> shared, int amount) {
  addressOf<Int64>(shared.ref.total).fetchAdd(amount);
  addressOf<Int32>(shared.ref.users).value++;
  addressOf<Float>(shared.ref.inner.real).value = 2.5;
  addressOf<Int16>((shared.ref).grid[1][2]).value = amount;
  final it = shared.ref;
  addressOf<Pointer<Shared>>(it.next).value = shared + amount;
  addressOf<Inner>(it.inner).ref.whole = 9;
}

int sum(Pointer<Int64> numbers, int count) {
  var sum = 0;
  for (var i = 0; i < count; i++) {
    sum += numbers[i];
  }
  return sum;
}

/// The last call reads what is in this frame.
int last(int by) {
  final numbers = stack<Int64>(40);
  for (var i = 0; i < 40; i++) {
    numbers[i] = i * by;
  }
  return sum(numbers, 40);
}

/// Each call has memory of its own.
int deep(int n) {
  final own = stack<Int64>(4);
  own[0] = n;
  own[3] = n * 2;
  return n > 0 ? deep(n - 1) + own[0] + own[3] : 0;
}

/// Each trip has the same.
bool isSame(int trips) {
  Pointer<Int64> before = nullptr;
  for (var i = 0; i < trips; i++) {
    final own = stack<Int64>(2);
    if (before != nullptr && (before != own || own[1] != i - 1)) return false;
    (before = own)[1] = i;
  }
  return true;
}

/// More than the pages that guard a stack.
int large(int n) {
  final bytes = stack<Uint8>(1 << 20)..clear(1 << 20);
  bytes[0] = 1;
  bytes[(1 << 20) - 1] = n;
  return bytes[0] + bytes[(1 << 20) - 1] + bytes[n];
}

/// Parts of words, at places that only a run tells.
int small(int n) {
  final bytes = stack<Int8>(3), words = stack<Int32>(3);
  bytes[n] = 7;
  bytes[1] = 2;
  for (var i = 0; i < 3; i++) {
    words[i] = i + n;
  }
  final pairs = stack<Inner>(2);
  pairs[1].whole = 4;
  pairs[0] = pairs[1];
  return bytes[n] + bytes[1] * 10 + words[n] * 100 + pairs[0].whole * 1000;
}

int mixed(int n) {
  final own = stack<Int64>(3)..clear(3);
  own[0] = n;
  own[n % 3] += 1;
  return own[0] * 10 + own[n % 3];
}

/// The frame of this is another one after each wait.
Future<int> waiting(int trips) async {
  var sum = 0;
  for (var i = 0; i < trips; i++) {
    sum += mixed(i);
    await null;
    sum += mixed(i * 2);
  }
  return sum;
}

Pointer<T> of<T extends SizedNativeType>() => stack<T>(0);

Pointer<Uint8> name() => text('same').start;

Future<void> main() async {
  final hello = text('hello wörld');
  Slice(buffer, 1 << 16).copyFrom(hello);
  final copy = Slice(buffer, hello.length);
  print([mostFrequent(copy), mostFrequent(hello.range(6)), copy.length]);
  print([hello.start[hello.length], text('').start.value, text('a\x00b')[2]]);
  print([text('').length, text('\ud800').length, name() == text('same').start]);

  final shared = memory<Shared>()..clear();
  change(shared, 3);
  change(shared, 4);
  final it = shared.ref;
  print([it.users, it.total, it.inner.real, it.inner.whole, it.grid[1][2]]);
  print(it.next == shared + 4);
  final counts = shared.cast<Counts>();
  print(addressOf<Int32>(counts.ref.of[7]).address - counts.address);
  for (final run in [
    () => addressOf<Int32>(counts.ref.of[256]),
    () => addressOf<Int64>(Struct.create<Shared>().total),
  ]) {
    try {
      run();
    } on ArgumentError catch (error) {
      print(error is IndexError ? 'no element' : error);
    }
  }
  memory.free(shared);

  print([last(3), deep(50), isSame(100), large(5), small(2), small(0)]);
  print(of<Int8>() != nullptr && of<Shared>() != nullptr);

  print(await Future.wait([waiting(20), waiting(30)]));

  numbers[3] = 5;
  Other.numbers[0] = 8;
  await Isolate.run(() {
    numbers[3]++;
    Other.numbers[1] = 9;
  });
  print([numbers[0], numbers[3], Other.numbers[0], Other.numbers[1]]);
  print([numbers.address % 8, buffer[1 << 15], buffer[(1 << 16) - 1]]);
}
