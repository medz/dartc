int state = 3;
int note(int x) {
  state = state * 10 + x;
  return x;
}

int stamp(int value, int last) => value * 10 + last;
int digit(Add? item) => item == null ? 6 : item.k;
int join(int n, {int high = 4, required int low}) => 100 * n + high * 10 + low;
int relay(int n, [int extra = 5]) {
  state = stamp(state, digit(n < 100 ? null : Add(7)));
  return n * 10 + extra;
}

int work(int n) => relay(join(n, low: note(2), high: note(1))) + state;

abstract class Op() {
  int apply(int x);
}

final class Add(final int k) implements Op {
  @override
  int apply(int n) => k + n;
}

final class Scale(final int k) implements Op {
  @override
  int apply(int n) {
    n++;
    return k * n;
  }

  @override
  bool operator ==(Object other) => other is Scale && other.k == k;

  @override
  int get hashCode => k * 13;
}

int key(Op op) => op.hashCode;
int observedValue(int n) => n + 42;
Add freshAdd(int i) {
  return Add(i);
}

int remainder(int n) => (-9223372036854775808 + n) % 1000000007;
int runningSum(int n, int h) {
  var total = 0;
  for (var i = 0; i < n; i++) {
    h = (h * 31 + i) & 255;
    total += h;
  }
  return total + h;
}

int prefixes(int n) {
  var h = -9223372036854775807;
  var sum = 0;
  for (var i = 0; i < n; i++) {
    h = (h * 37 - i * 13 + 1) & 4095;
    sum += h;
  }
  return sum + h;
}

enum Mark() {
  first,
  last,
}

int trail(int n) {
  Add? previous;
  var sum = 0;
  for (var i = 0; i < n + 2; i++) {
    final item = freshAdd(i);
    if (previous != null) sum += previous.k;
    previous = item;
  }
  return sum;
}

int route(Op op, int n) => op.apply(n + 1) + n;

Object? pick({Object? z, bool swap = true, required Object? a}) {
  if (swap) return a;
  return z;
}

Object? relayObject(Object? first, {required Object? second}) =>
    pick(a: second, z: first);
Object? omitObject(Object? first) => pick(a: first, swap: false);

String? forward(String? text) => text;
bool isPresent(String? text, bool replace) {
  String? value;
  try {
    if (replace) value = forward(text);
  } catch (_) {
    return false;
  }
  return value != null;
}

int assign(Add? value, Add? next, bool replace) {
  try {
    if (replace && (value = next) == null) throw 7;
  } on int catch (e) {
    return value == null ? e : 0;
  }
  return value == null ? 0 : value.k;
}

final class Holder(final int n) {
  Object? choose(Object? first, {required Object? other}) =>
      n == 0 ? other : first;
}

int checked(int n) {
  if (n < 2) throw n;
  return n + 3;
}

int below(int n) {
  if (n < 1) throw n - 10;
  return n;
}

int transit(int n) => below(n) + 50;
int trap(int n) {
  try {
    return below(n);
  } on int catch (_) {
    return 111;
  }
}

int twice(int n) => trap(n) + trap(n + 1);
int report(int n) {
  print(n);
  return n + 1;
}

void main(List<String> args) {
  final n = args.length;
  print(work(n));
  print(state);
  state = 7;
  print(work(n));
  print(state);
  print(join(n, low: n + 1));
  final a = Add(3);
  print(a.apply(n));
  print(route(a, n));
  print(route(Scale(4), n));
  try {
    print(checked(n));
  } on int catch (e) {
    print(e + 100);
  }
  try {
    print(transit(n));
  } on int catch (e) {
    print(e + 200);
  }
  print(report(n + 400));
  final b = Scale(9);
  print(identical(relayObject(a, second: b), b) ? 1 : 0);
  // Pass the same declared Object? both ways with several
  // representations.
  if (!identical(relayObject(b, second: '水'), '水')) throw 1;
  if (!identical(relayObject(false, second: n), n)) throw 2;
  if (!identical(relayObject(n, second: -0.0), -0.0)) throw 3;
  if (!identical(relayObject(-0.0, second: true), true)) throw 4;
  if (relayObject(true, second: null) != null) throw 5;
  if (omitObject(b) != null) throw 6;
  if (assign(a, null, false) != 3 ||
      assign(a, null, true) != 7 ||
      assign(null, a, true) != 3) {
    throw 7;
  }
  if (!isPresent('水', true) || isPresent('水', false) || isPresent(null, true)) {
    throw 8;
  }
  print(identical(Holder(n).choose(a, other: b), b) ? 1 : 0);
  print(twice(n));
  print(key(a) == a.hashCode ? 1 : 0);
  print(key(Scale(n + 1)));
  print(observedValue(n));
  print(trail(n));
  print(remainder(n));
  print(prefixes(n));
  print(runningSum(n, 17));
  final mark = n == 0 ? Mark.first : Mark.last;
  print(identical(mark, Mark.first) ? 1 : 0);
}
