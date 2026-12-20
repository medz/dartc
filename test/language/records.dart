int order = 0;

int first(int n) {
  order = order * 10 + 1;
  return n + 7;
}

int second(int n) {
  order = order * 10 + 2;
  if (n != 0) throw n;
  return 42;
}

// Even the field the caller never reads can throw.
int project(int n) => (first(n), second(n)).$1;

int read(Object value) {
  try {
    return value as int;
  } on TypeError {
    return -1;
  }
}

void inspect(Object value, int n) {
  print(value is (int, {int x}));
  print(value is (int, {int y}));
  print(identical(value, n));
  print(identical(value, (n, y: n + 1)));
  print(identical(value, (n, x: n)));
  print(identical(value, (x: n + 1, n)));
}

void main(List<String> args) {
  final n = args.length;
  try {
    print(project(n));
  } on int catch (number) {
    print(number);
  }
  print(order);
  print(read(n == 0 ? n : 'bad'));
  inspect((n, x: n + 1), n);
}
