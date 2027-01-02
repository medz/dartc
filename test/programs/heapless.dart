import 'dart:ffi';
import 'dart:math';

import 'dartc:memory';

/// What `@heapless` lets through does what it does elsewhere.
@heapless
int hash(Slice<Uint8> text) {
  var hash = 7;
  for (var i = 0; i < text.length; i++) {
    hash = (hash ^ text[i]) * 31;
  }
  return hash;
}

@heapless
(int, double) halves(int n) => (n ~/ 2, n / 2);

@heapless
int? half(int n) => n.isEven ? n >> 1 : null;

@heapless
double length(double x, double y) => sqrt(x * x + y * y);

@heapless
int fibonacci(int n) => n < 2 ? n : fibonacci(n - 1) + fibonacci(n - 2);

@heapless
int remainder(int a, int b) => a % b;

@heapless
int whole(double number) => number.toInt();

@heapless
int sure(int n) => half(n)!;

final class Link extends Struct {
  external Pointer<Link> before;
  @Int64()
  external int number;
}

/// Each piece holds the one before it.
@heapless
int chain(int count) {
  final arena = Arena.open();
  Pointer<Link> last = nullptr;
  for (var i = 0; i < count; i++) {
    final next = arena.tryAllocate<Link>();
    if (next == nullptr) return -1;
    next.ref
      ..before = last
      ..number = i;
    last = next;
  }
  var sum = 0;
  while (last != nullptr) {
    sum += last.ref.number;
    last = last.ref.before;
  }
  arena.close();
  return sum;
}

extension type const Meters(double value) {
  @heapless
  Meters operator +(Meters other) => Meters(value + other.value);
}

String _error(Object? Function() run) {
  try {
    return '${run()}';
  } catch (error) {
    return '${error is Error}';
  }
}

void main() {
  final text = Slice(memory<Uint8>(16), 16);
  for (var i = 0; i < 16; i++) {
    text[i] = 0x61;
  }
  final (low, exact) = halves(7);
  print([hash(text), low, exact, half(8), half(7), fibonacci(15)]);
  print([length(3, 4), chain(10000), (Meters(1.5) + Meters(2)).value]);
  print([remainder(-7, 3), whole(2.9), sure(6)]);
  print(_error(() => remainder(1, text[0] - 0x61)));
  print(_error(() => whole(double.nan)));
  print(_error(() => sure(3)));
  print(_error(() => hash(text.range(3, 17))));
  print(_error(() => text[16]));
  print(_error(() => text[-1]));
  memory.free(text.start);
}
