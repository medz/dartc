/// A type test compares what a class gives its supertype, wherever these
/// arguments come from.
/// [Super-interface](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/subtyping.md#L225-L226)
library;

import 'dart:collection';

class Pair<A, B> {}

/// Its own arguments in the other order, one of them twice, and one it drops.
class Turned<A, B> extends Pair<B, A> {}

class Twice<T> implements Pair<T, T> {}

class Maybe<T> implements Pair<T?, int> {}

class Nested<T> implements Pair<List<T>, T> {}

class Fixed extends Turned<int, String> {}

class Numbers extends ListBase<int> {
  int length = 0;
  int operator [](int index) => index;
  void operator []=(int index, int value) {}
}

bool _is<T>(Object? value) => value is T;

String _tests(Object value) => [
  _is<Pair<int, String>>(value),
  _is<Pair<String, int>>(value),
  _is<Pair<Object, num>>(value),
  _is<Pair<int?, int>>(value),
  _is<Pair<List<num>, num>>(value),
  _is<Pair<Object?, Object?>>(value),
  _is<Pair<Never, Never>>(value),
].map((t) => t ? '1' : '0').join();

enum Level { low, middle, high }

void main() {
  for (final value in <Object>[
    Turned<int, String>(),
    Turned<String, int>(),
    Twice<int>(),
    Maybe<int>(),
    Maybe<String>(),
    Nested<int>(),
    Fixed(),
    Twice<Never>(),
  ]) {
    print(_tests(value));
  }
  for (final value in <Object>[<int>[], <num>[], const <Never>[], Numbers()]) {
    print([
      _is<List<int>>(value),
      _is<Iterable<num>>(value),
      _is<List<Object>>(value),
      _is<List<String>>(value),
      _is<Iterable<int>?>(value),
    ]);
  }
  for (final level in Level.values) {
    print('${level.name} $level ${level.runtimeType == Level}');
  }
}
