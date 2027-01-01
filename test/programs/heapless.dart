import 'dart:math';

import 'package:dartc/memory.dart';

/// What `@heapless` lets through does what it does elsewhere.
@heapless
int hash(Address text, int length) {
  var hash = 7;
  for (var i = 0; i < length; i++) {
    hash = (hash ^ (text + i).uint8) * 31;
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

/// Each piece holds the one before it.
@heapless
int chain(int count) {
  final arena = Arena.tryOpen();
  if (arena == Arena.zero) return -1;
  var last = Address.zero;
  for (var i = 0; i < count; i++) {
    final next = arena.tryAllocate(16);
    if (next == Address.zero) return -1;
    next.int64 = last.value;
    (next + 8).int64 = i;
    last = next;
  }
  var sum = 0;
  while (last != Address.zero) {
    sum += (last + 8).int64;
    last = Address(last.int64);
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
  final text = Address.allocate(16)..fill(16, 0x61);
  final (low, exact) = halves(7);
  print([hash(text, 16), low, exact, half(8), half(7), fibonacci(15)]);
  print([length(3, 4), chain(10000), (Meters(1.5) + Meters(2)).value]);
  print([remainder(-7, 3), whole(2.9), sure(6)]);
  print(_error(() => remainder(1, text.uint8 - 0x61)));
  print(_error(() => whole(double.nan)));
  print(_error(() => sure(3)));
  text.free();
}
