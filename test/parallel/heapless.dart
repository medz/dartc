import 'dart:ffi';

import 'dartc:memory';

/// Each would share its work elsewhere, also as a part of [main].
@heapless
int twice(int n) => count(n, 7) + count(n + 1, 9);

@heapless
int count(int n, int by) {
  var sum = 0;
  for (var i = 0; i < 100000000; i++) {
    sum = (sum ^ i) * by + n;
  }
  return sum;
}

/// Becomes the same as [_copy].
@heapless
int copy(Pointer<Int64> to, Pointer<Int64> from, int count) =>
    _copy(to, from, count);

int _copy(Pointer<Int64> to, Pointer<Int64> from, int count) {
  Slice(to, count).copyFrom(Slice(from, count));
  return count;
}

@heapless
int fill(Pointer<Int64> to, int count) {
  for (var i = 0; i < count; i++) {
    to[i] = i * 7 + (i ^ 5);
  }
  var sum = 0;
  for (var i = 0; i < count; i++) {
    sum += to[i] * 3;
  }
  return sum;
}

void main(List<String> arguments) {
  final n = arguments.length;
  final from = memory<Int64>(1 << 20), to = memory<Int64>(1 << 20);
  final sum = fill(from, 1 << 20);
  final copied = copy(to, from, 1 << 20);
  print([
    copied,
    sum == fill(to, 1 << 20),
    twice(n),
    count(n, 7) + count(n, 9),
  ]);
}
