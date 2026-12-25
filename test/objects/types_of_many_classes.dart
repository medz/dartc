// The class of an object tells its type and that of a supertype, with the type
// arguments that the object holds. So many classes have a table for that.
// https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L21377-L21381
import 'dart:async';

abstract class Source<T> {
  Type get type => T;
  bool holds(Object? value) => value is T;
}

abstract class Pair<S, T> extends Source<T> {
  Type get first => S;
}

class A<T> extends Source<T> {}

class B<T> extends Source<T?> {}

class C<T> extends Source<List<T>> {}

class D<T> extends Source<Map<T, List<T?>>> {}

class E<T> extends Source<FutureOr<T>> {}

class F<T> extends Source<(T, {T? named})> {}

class G<T> extends Source<T Function(int, [String?])> {}

class H<T> extends Source<T Function<S>(S)> {}

class I<S, T> extends Pair<T, S> {}

class J<S, T> extends Pair<List<S>, Map<S, T>> {}

class K<S, T> extends I<T, S?> {}

class L extends Source<int> {}

class M extends C<String> {}

class N<T extends Source<Object?>> extends Pair<T, C<T>> {}

List<Source<Object?>> of<S, T>() => [
  ...[A<T>(), B<T>(), C<T>(), D<T>(), E<T>(), F<T>(), G<T>(), H<T>()],
  ...[I<S, T>(), J<S, T>(), K<S, T>(), L(), M(), N<A<T>>()],
];

/// A list whose own type refuses what is not [T] or null.
List<Object?> room<T>() => List<T?>.filled(1, null);

bool takes(List<Object?> list, Object? value) {
  try {
    list[0] = value;
    return true;
  } on TypeError {
    return false;
  }
}

void main() {
  final all = [
    ...of<int, Duration>(),
    ...of<Duration?, Object>(),
    ...of<void, List<Duration>>(),
  ];
  final values = <Object?>[
    null,
    1,
    Duration.zero,
    [Duration.zero],
    <Duration, List<Duration?>>{},
    (Duration.zero, named: null),
    C<A<Duration>>(),
    Future<Duration>.value(Duration.zero),
  ];
  for (final source in all) {
    print('${source.runtimeType}: ${source.type}');
    print(
      [
        ...values.map(source.holds),
        source is Source<Duration>,
        source is Source<Duration?>,
        source is Source<Object>,
        source is Source<List<Object>>,
        source is Source<FutureOr<Duration>>,
        source is Pair<Object, Object?>,
        source is C<Object>,
      ].map((b) => b ? 1 : 0).join(),
    );
    if (source is Pair) print(source.first);
  }
  final rooms = [
    ...[room<A<Duration>>(), room<A<Object?>>(), room<B<Duration>>()],
    ...[room<C<Object>>(), room<D<Duration?>>(), room<E<List<Object>>>()],
    ...[room<H<Object>>(), room<I<int, Object>>(), room<J<num, Object>>()],
    ...[room<K<int, Duration>>(), room<L>(), room<N<A<Object>>>()],
    ...[room<Source<Duration>>(), room<Pair<Object, Object?>>()],
  ];
  for (final room in rooms) {
    print(all.map((source) => takes(room, source) ? 1 : 0).join());
  }
  final types = {for (final source in all) source.runtimeType};
  print(types.length);
  print(types.contains(D<Duration>));
  print(types.contains(D<int>));
}
