import 'dart:async';

late (
  Map<A, List<B>> Function<A, B extends A>(A, {B b, int c}),
  Map<X, List<Y>> Function<X, Y extends X>(X, {int c, Y b}),
)
same;

late (void Function<A, B>(A, B), void Function<A, B>(B, A)) different;

late (Never, int, num, FutureOr<num>, Object, Object?) chain;

late (
  int Function(num, [String, int]),
  num Function(int, [String]),
  num? Function(int),
  void Function(Never),
  Function,
  Object,
)
functions;

late ((int, {String a}), (num, {String a}), (num?, {Object a}), Record) records;

late (
  List<T> Function<T extends num>(Object, {T? t}),
  Iterable<T> Function<T extends num>(T, {T? t}),
  Iterable<num> Function<T extends num>(T, {T t}),
)
generic;

late (
  int,
  String,
  int Function(int),
  int Function({int a}),
  int Function({required int b}),
  int Function<T>(T),
  int Function<T extends num>(T),
  (int, int),
  (int, {int a}),
  List<int>,
  Future<String>,
)
unrelated;

late (num, Object, int) bounds;

late (
  FutureOr<Never>,
  FutureOr<Null>,
  FutureOr<dynamic>,
  FutureOr<Object>,
  FutureOr<int?>?,
  List<FutureOr<int?>?>,
)
toNormalize;

abstract class Bounded<T extends num> {
  Map<S, List<T>> method<S extends T>(S value, U Function<U extends S>(U, T) f);
}
