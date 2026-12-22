// A closure and a generator share a variable across suspensions.
Iterable<int> to(int n) sync* {
  var sum = 0;
  int add(int x) => sum += x;
  for (var i = 0; i < n; i++) {
    add(i);
    yield sum;
  }
  Iterable<int> inner() sync* {
    yield sum;
    sum *= 2;
    yield add(1);
  }

  yield* inner();
  yield sum;
}

void main() {
  print(to(4).toList());
  final up = (int k) sync* {
    yield k;
    yield k + 1;
  };
  print(up(3).join(','));
}
