// Equal types show the same text, whether the compiler knows them or the program
// makes them. So a function type has numbers for the names of its type
// parameters, and its named parameters in the order of the alphabet.
// [Type.toString](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/type.dart#L44-L45)
import 'dart:async';

typedef Generic = T Function<T extends num>(T a, {required int z, String? b});

class A<T> {
  List<T> method({required T z, int? a}) => [];
  X generic<X extends T>(X x, [T? y]) => x;
}

enum E { x }

void named({int? b, int? a}) {}
void required({required int b, String? a}) {}
void optional(int a, [String? b, double c = 0]) {}
T generic<T extends Object>(T a, {T? z, List<T>? b}) => a;
void nested({void Function<U extends num>(U, num)? z, int? a}) {}

Type of<T>() => T;

/// The type of a function that takes lists in lists, [depth] of them, which only
/// a run tells.
Type deep<T>(int depth) => depth == 0
    ? of<void Function<Q>(Q, void Function<R extends Q>(T, R))>()
    : deep<List<T>>(depth - 1);

void show<T>() {
  print(T);
  print([
    of<List<T>>(),
    of<T?>(),
    of<(T,)>(),
    of<(T, {int z, T a})>(),
    of<T Function(T, {T? q, required int p})>(),
    of<T Function(T, [int, T?])>(),
    of<S Function<S extends T>(S, T)>(),
    of<FutureOr<T>>(),
  ]);
}

void main() {
  show<int>();
  show<int?>();
  show<void>();
  show<Null>();
  show<Never>();
  show<Object>();
  show<A<String?>>();
  show<Generic>();
  show<(int, {A<int> b})>();
  show<void Function({int? b, int? a})>();

  print([
    named.runtimeType,
    required.runtimeType,
    optional.runtimeType,
    generic.runtimeType,
    generic<num>.runtimeType,
    nested.runtimeType,
    A<int>().method.runtimeType,
    A<String>().generic.runtimeType,
    A<int>().generic<int>.runtimeType,
  ]);
  final made = deep<int>([1, 2].length);
  final known =
      of<void Function<S>(S, void Function<A extends S>(List<List<int>>, A))>();
  print(made);
  print((made == known, '$made' == '$known'));
  print([named].runtimeType);
  print([nested].runtimeType);
  print(<void Function<Q>(Q)>[].runtimeType);
  print(<void Function<A>(void Function<B>(A, B))>[].runtimeType);
  for (final Object o in [
    A<int>(),
    A<List<A<int>>>(),
    E.x,
    <int>{},
    {1: 'a'},
    [1].map((e) => '$e'),
    (1, a: 'b'),
    (A<int>(),),
    int,
  ]) {
    print(o.runtimeType);
  }

  final dynamic text = 'x';
  try {
    print(text as int);
  } on TypeError catch (e) {
    print(e);
  }
}
