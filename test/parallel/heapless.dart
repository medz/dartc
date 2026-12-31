import 'dartc:memory';

/// Each would share its work elsewhere. They call themselves, so that they are
/// not made part of [main].
@heapless
int twice(int n) => n > 9 ? twice(n >> 1) : _count(n, 7) + _count(n + 1, 9);

int _count(int n, int by) {
  var sum = 0;
  for (var i = 0; i < 100000000; i++) {
    sum = (sum ^ i) * by + n;
  }
  return sum;
}

@heapless
void copy(Address to, Address from, int times) {
  to.copyFrom(from, 8 << 20);
  if (times > 1) copy(from, to, times - 1);
}

@heapless
int fill(Address to, int count) {
  for (var i = 0; i < count; i++) {
    (to + i * 8).int64 = i * 7 + (i ^ 5);
  }
  var sum = 0;
  for (var i = 0; i < count; i++) {
    sum += (to + i * 8).int64 * 3;
  }
  return count > 1 << 28 ? fill(to, count >> 1) : sum;
}

void main(List<String> arguments) {
  final n = arguments.length;
  final from = Address.allocate(8 << 20), to = Address.allocate(8 << 20);
  final sum = fill(from, 1 << 20);
  copy(to, from, 1 + 2 * n);
  print([sum == fill(to, 1 << 20), twice(n)]);
}
