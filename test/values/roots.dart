class Cell(var Object? value);

// The returned Cell has no other owner once this call returns. The loop keeps
// it a call, whose result has to be allocated.
Object? make(int n) {
  while (n < 0) {
    n = -n;
  }
  return Cell(n);
}

int decode(Object? x) => (x as Cell).value as int;

int churn(int n) {
  var result = 0;
  for (var i = 0; i < n; i++) {
    result += decode(make(i));
  }
  return result;
}

void store(Cell holder, int n) {
  holder.value = make(n);
}

int field(int n) {
  final holder = Cell(null);
  churn(n);
  store(holder, n);
  final sum = churn(n);
  return sum + decode(holder.value);
}

Object? Function(Object?) swap(Object? initial) {
  Object? saved = initial;
  return (Object? next) {
    final old = saved;
    saved = next;
    return old;
  };
}

void fill(Object? Function(Object?) turn, int n) {
  if (turn(make(n)) != null) throw n;
}

int captured(int n) {
  final turn = swap(null);
  fill(turn, n);
  final sum = churn(n);
  return sum + decode(turn('replaced'));
}

int frame(int n) {
  final saved = make(n);
  final sum = churn(n);
  return sum + decode(saved);
}

// More independent words than either target has preserved registers.
int many(int n) {
  final v0 = make(n + 0);
  final v1 = make(n + 1);
  final v2 = make(n + 2);
  final v3 = make(n + 3);
  final v4 = make(n + 4);
  final v5 = make(n + 5);
  final v6 = make(n + 6);
  final v7 = make(n + 7);
  final v8 = make(n + 8);
  final v9 = make(n + 9);
  final v10 = make(n + 10);
  final v11 = make(n + 11);
  final sum = churn(n);
  return sum +
      decode(v0) +
      decode(v1) +
      decode(v2) +
      decode(v3) +
      decode(v4) +
      decode(v5) +
      decode(v6) +
      decode(v7) +
      decode(v8) +
      decode(v9) +
      decode(v10) +
      decode(v11);
}

int caught(int n) {
  final saved = make(n);
  try {
    final bad = saved as String;
    print(bad);
  } on TypeError {
    final sum = churn(n);
    return sum + decode(saved);
  }
  return 0;
}

class Forward() {
  int take(int i) => i;

  @override
  Object? noSuchMethod(Invocation call) {
    churn(3);
    if (call.isMethod && call.memberName == #take) {
      return call.positionalArguments[1];
    }
    throw 1;
  }
}

void main(List<String> args) {
  final n = args.length + 9;
  print(field(n));
  print(captured(n));
  print(frame(n));
  print(many(n));
  print(caught(n));
  // The shape mismatch reaches the override with the only reference
  // to the second argument in the Invocation while the handler allocates.
  final dynamic receiver = Forward();
  if (decode(receiver.take(n, make(n))) != n) throw 2;
}
