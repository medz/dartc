// Types show the same text whether the compiler knows them or the program makes
// them. A function type that the compiler knows keeps the names of its type
// parameters and shows its named parameters as the function declares them.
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
