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

@heapless
void copy(Address to, Address from) => to.copyFrom(from, 8 << 20);

@heapless
int fill(Address to, int count) {
  for (var i = 0; i < count; i++) {
    (to + i * 8).int64 = i * 7 + (i ^ 5);
  }
  var sum = 0;
  for (var i = 0; i < count; i++) {
    sum += (to + i * 8).int64 * 3;
  }
  return sum;
}

void main(List<String> arguments) {
  final n = arguments.length;
  final from = Address.allocate(8 << 20), to = Address.allocate(8 << 20);
  final sum = fill(from, 1 << 20);
  copy(to, from);
  print([sum == fill(to, 1 << 20), twice(n), count(n, 7) + count(n, 9)]);
}
