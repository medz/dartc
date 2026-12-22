class Mark(final int n) {
  int calls = 0;

  @override
  bool operator ==(Object other) {
    calls++;
    return other is Mark && n == other.n;
  }

  @override
  int get hashCode => n;

  @override
  String toString() => 'mark($n)';
}

class const Item(final Object? value) {
  static const Object zero = Item(Item(-0.0));
}

abstract class Reader() {
  Object read(int n);
}

class A() implements Reader {
  Object? value;
  @override
  int read(int n) => n + 1;
}

class B() implements Reader {
  Object? value;
  @override
  String read(int n) => '水𝄞$n';
}

Object? pass(Object? x) => x;
dynamic relay(dynamic x) => x;
Object requiredValue(Object x) => x;

Object read(Reader r, int n) => r.read(n);

void visit(dynamic obj, dynamic x) {
  obj.value = obj.read(x);
  print(obj.value);
  obj.value = null;
  print(obj.value);
}

void check(bool holds, int item) {
  if (!holds) throw item;
}

Object choose([dynamic x = const Object()]) => x ?? 'absent';

void identity() {
  const a = Item.zero;
  const other = Item(Item(0.0));
  check(identical(pass(a), const Item(Item(-0.0))), 1);
  check(!identical(pass(a), pass(other)), 2);
  check(
    identical(
      pass('é水'),
      'é'
      '水',
    ),
    3,
  );
  check(!identical(pass(0.0), pass(-0.0)), 4);
  check(pass(0.0) == pass(-0.0), 5);
  check(pass(double.nan) != pass(double.nan), 6);
  check(identical(pass(double.nan), pass(double.nan)), 7);
  check(!identical(pass(double.nan), pass(-double.nan)), 8);
  check(identical(pass(-9223372036854775808), pass(-9223372036854775808)), 9);
  check(pass(9223372036854775807) == 9223372036854775807, 10);
  check(identical(pass(choose()), const Object()), 17);
  check(choose(null) == 'absent' && choose(0) == 0, 23);
  final construct = Object.new;
  check(!identical(pass(construct()), Object()), 18);
  print(pass(1.25));
  print(pass('𝄞\udc00|\ud800'));
  check(pass(1e-7).toString() == '1e-7', 33);
  check(pass(1e-6).toString() == '0.000001', 34);
  check(pass(1e20).toString() == '100000000000000000000.0', 35);
  check(pass(1e21).toString() == '1e+21', 36);
}

/// Which comparisons hold, told by a branch, a choice and a value each.
int relations(double a, double b) {
  var held = 0;
  if (a < b) held += 1;
  if (!(a < b)) held += 2;
  if (a <= b) held += 4;
  if (!(a > b)) held += 8;
  held += a >= b ? 16 : 0;
  held += !(a <= b) ? 32 : 0;
  final less = a < b, more = a > b;
  return less == more ? held + 64 : held;
}

void order() {
  const values = [double.negativeInfinity, -1.0, 0.0, 1.5, double.infinity];
  for (final (i, a) in values.indexed) {
    for (final (k, b) in values.indexed) {
      final expected = i < k
          ? 1 + 4 + 8
          : i == k
          ? 2 + 4 + 8 + 16 + 64
          : 2 + 16 + 32;
      check(relations(a, b) == expected, 40);
    }
    check(relations(a, double.nan) == 2 + 8 + 32 + 64, 41);
    check(relations(double.nan, a) == 2 + 8 + 32 + 64, 42);
  }
  check(relations(-0.0, 0.0) == relations(0.0, 0.0), 43);
  check(relations(double.nan, double.nan) == 2 + 8 + 32 + 64, 44);
}

int observed = 0;

void effects(int n) {
  int order = 0;
  final m = Mark(n);
  Object? step(int i, Object? x) {
    order = order * 10 + i;
    return x;
  }

  check(step(1, m) == step(2, m), 11);
  check(step(3, m) != step(4, null), 12);
  check(step(5, null) != step(6, m), 13);
  check(order == 123456 && m.calls == 1, 14);

  // The setter accepts an unboxed int, but the assignment still yields
  // the original dynamic value. Heap activity must not change a binding.
  check((m.calls = relay(n + 43)) == n + 43, 15);
  // Distinct record shapes cannot be identical. Matching shapes
  // and identical fields would leave the result unspecified.
  int digit(int n) {
    order = order * 10 + n;
    return n;
  }

  order = 0;
  check(!identical((digit(1),), (digit(2), digit(3))), 19);
  check(order == 123, 20);
  final dynamic scalar = n;
  try {
    scalar.calls = digit(4);
    throw 21;
  } on NoSuchMethodError {
    check(order == 1234, 22);
  }

  int? last = n;
  try {
    last = relay(n == 0 ? 9 : 'bad');
    last = relay('bad');
  } on TypeError {
    check(last == (n == 0 ? 9 : n), 24);
    last = n + 11;
  }
  check(last == n + 11, 25);

  observed = m.calls;
  Object? saved;
  Object? get() => saved;
  Object? set(Object? x) {
    saved = x;
    return get();
  }

  print(set(m)!);
  check(observed == n + 43, 16);
  set('ø');
  print(get());
  set(true);
  print(get());
  set(null);
  print(get());
}

void shorted(Mark? mark, dynamic reader) {
  int next = 0;
  final old = mark?.calls++;
  final text = reader?.read(next++).toString();
  if (mark == null) {
    check(old == null && text == null && next == 0, 26);
  } else {
    check(old == 0 && mark.calls == 1, 27);
    check(text == '1' && next == 1, 28);
    try {
      reader.read(next++, next++);
    } on NoSuchMethodError {
      check(next == 3, 29);
      return;
    }
    throw 30;
  }
}

void checked(Object? value) {
  try {
    print(requiredValue(relay(value)));
  } on TypeError {
    print('type');
  }
}

int recover(Object? value) {
  if (value == null) return -1;
  try {
    if (value is int) throw 3;
    return value as int;
  } on int catch (e) {
    return e;
  } catch (_) {
    return 17;
  }
}

int abrupt(int n) {
  try {
    for (var i = 0; i < n; throw i) {
      if (n == 1 || (throw 7)) i += 5;
    }
    return 3;
  } on int catch (e) {
    return e;
  }
}

void main(List<String> args) {
  order();
  final n = args.length;
  Reader first = A();
  if (n != 0) first = B();
  final second = n == 0 ? B() : A();
  // A wider function type leaves the actual target's return ABI intact.
  // A choice of targets can also require a joint representation.
  final Object Function(int) one = A().read;
  final selected = first.read;
  check(one.call(n) == n + 1, 31);
  check(selected(n) == read(first, n), 32);
  print(read(first, n));
  visit(second, n);
  checked(false);
  checked(null);
  check(recover(n == 0 ? n : 'x') == (n == 0 ? 3 : 17), 37);
  check(abrupt(n) == (n == 0 ? 3 : 5), 38);
  check(abrupt(n + 1) == (n == 0 ? 5 : 7), 39);
  effects(n);
  shorted(null, null);
  shorted(Mark(n), A());
  identity();
}
