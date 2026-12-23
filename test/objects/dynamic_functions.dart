// What a function has through Object and dynamic.
int twice(int x) => 2 * x;
T same<T extends num>(T x) => x;

class Counter {
  int count = 0;
  int add([int by = 1]) => count += by;
}

void main() {
  final counter = Counter();
  Object a = counter.add, b = counter.add, c = twice;
  print(a == b);
  print(a.hashCode == b.hashCode);
  print(a == c);
  print(c.hashCode == twice.hashCode);
  print(c is int Function(int));
  print(c is String Function(int));
  print(a is Function);
  dynamic d = c;
  print(d(4));
  print(d.call(5));
  d = a;
  print(d(3));
  print(d());
  d = same;
  print(d(3));
  print(d<double>(3.5));
  try {
    d(3, 4);
  } on NoSuchMethodError {
    print("refused");
  }
  try {
    d("x");
  } on TypeError {
    print("refused");
  }
}
