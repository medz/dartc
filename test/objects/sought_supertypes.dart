// A test of an open type looks for the class of that type among the supertypes
// of the value's class. Here some classes come up only there, in an argument of
// another supertype, or as the future that a FutureOr stands for.
// https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/subtyping.md#L130-L256
import 'dart:async';

abstract class Unsought<T> {}

abstract class Shelf<T> implements Unsought<T> {}

abstract class Item {}

abstract class Fruit extends Item {}

class Apple extends Fruit implements Comparable<Fruit> {
  int compareTo(Fruit other) => 0;
}

class Basket<T> implements Shelf<List<T>> {}

class AppleBasket extends Basket<Apple> {}

class Rack<S, T> extends Basket<(S, T)> implements Comparable<Rack<T, S>> {
  int compareTo(Rack<T, S> other) => 0;
}

class Later<T> extends Stream<T> implements Shelf<Future<T>> {
  StreamSubscription<T> listen(
    void Function(T)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => throw UnsupportedError('listen');
}

class Soon<T> implements Future<T> {
  dynamic noSuchMethod(Invocation invocation) => null;
}

abstract class Sink<T> {}

abstract class Plant {}

class Tree extends Plant {}

class TreeSink implements Sink<void Function(Plant)> {}

bool isA<T>(Object? value) => value is T;

void main() {
  final values = <Object?>[
    null,
    Apple(),
    AppleBasket(),
    Basket<int>(),
    Rack<int, String>(),
    Later<Apple>(),
    Future<Apple>.value(Apple()),
    [Apple()],
    Soon<Apple>(),
    TreeSink(),
    (Plant _) {},
  ];
  for (final test in [
    isA<Item>,
    isA<Comparable<Apple>>,
    isA<Comparable<Object>>,
    isA<Comparable<Rack<String, int>>>,
    isA<Shelf<Object>>,
    isA<Shelf<List<Item>>>,
    isA<Shelf<Iterable<Item>>>,
    isA<Shelf<List<(num, Object)>>>,
    isA<Shelf<FutureOr<Item>>>,
    isA<FutureOr<Item>>,
    isA<FutureOr<int>?>,
    isA<Stream<Item>>,
    isA<Iterable<Item>?>,
    isA<Never>,
    isA<Sink<void Function(Tree)>>,
    isA<Sink<Function>>,
    isA<Sink<void Function(Object)>>,
    isA<Object? Function(Tree)>,
  ]) {
    print(values.map((value) => test(value) ? 1 : 0).join());
  }
}
