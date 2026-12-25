/// Bodies whose expressions have types that are easy to get wrong.
library;

import 'dart:async';

void main() {
  print(promoted(3, null));
  print(const Constants<int>().empty);
  print([bounds(), Leaf().both(1), Kind.of(1), joined(true)]);
  print(records().then(print));
  print(3.tripled);
}

// Promotion.

bool promoted(Object value, List<int>? list) {
  if (value is! String) value = 'none';
  final isLong = value.length > 3;
  list?.add(1);
  final some = list ?? const [];
  Object? other = some;
  if (other is List<int> && isLong) return other.isEven;
  try {
    other = value;
  } finally {
    list = null;
  }
  return other == '';
}

extension on List<int> {
  bool get isEven => length.isEven;
}

T largest<T extends Comparable<T>>(T a, T b) {
  var best = a;
  for (final next in [a, b]) {
    if (next.compareTo(best) > 0) best = next;
  }
  return best;
}

S? kept<S extends Object?>(S? value) {
  if (value == null) return null;
  final known = value;
  return known;
}

// Type arguments.

T? unbounded<T>() => null;
T? bounded<T extends Object?>() => null;

List<Object?> bounds() {
  // ignore: inference_failure_on_function_invocation
  final a = unbounded(), b = bounded();
  final d = [1, 2.5].map((x) => x * 2).toList()..add(3);
  final e = {for (final x in d) '$x': x, ...?null};
  final f = d.fold(0, (sum, x) => sum + x.toInt());
  return [a, b, d, e, f, largest(1, 2), kept(3)];
}

class const Constants<T>({final List<T> empty = const []}) {
  Map<T, List<T>> get none => const {};
}

// Members.

class Base() {
  num get value => 1;
  num add(num a) => a;
}

mixin Narrow on Base {
  @override
  int get value;
  int get next => value + super.add(1).toInt();
}

class Middle() extends Base {
  @override
  int get value => 2;
}

class Leaf() extends Middle with Narrow {
  num both(int a) => super.value + super.add(a);
}

enum Kind {
  one,
  two;

  factory of(int value) => value == 1 ? one : .two;
}

extension on int {
  int get _more => this * 2;
  int get tripled => _more + this;
}

extension on num {
  double get _more => this / 2;
  double get half => _more;
}

// The least upper bound goes by the longest way to `Object`.

class Root() {}

mixin First {}

mixin Second {}

abstract class Tag() {}

abstract class OwnTag() implements Tag {}

class Stem() extends Root with First, Second {}

class Left() extends Stem implements OwnTag {}

class Right() extends Stem implements OwnTag {}

Stem joined(bool isLeft) {
  final stem = isLeft ? Left() : Right();
  print(1.half);
  return stem;
}

// Contexts.

Future<(Map<String, Object?>, int?)> records() async {
  if (await Future.value(true)) return ({'a': 1}, null);
  final FutureOr<num> later = Future.value(1);
  final value = await later;
  return switch (value) {
    int() => ({'b': value}, value),
    > 1 && < 2 => (const <String, int>{}, 1),
    _ => ({'c': value.toDouble()}, null),
  };
}
