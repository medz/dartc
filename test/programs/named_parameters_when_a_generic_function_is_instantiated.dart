// official: Dart 3.14.0 tells function types apart by the order of named parameters (#60).
typedef F = void Function<T>({T? a, T? z});
typedef IntFunction = void Function({int? a, int? z});
typedef Nested = void Function({
  num? a,
  void Function<U extends num>(U, num)? z,
});
void top<T>({T? z, T? a}) {}
void nested<T>({void Function<U extends T>(U, T)? z, T? a}) {}
void check(F f) {
  final type = f<int>.runtimeType;
  print(type == IntFunction);
  print(type == top<int>.runtimeType);
}

void main() {
  void local<T>({T? z, T? a}) {}
  print(top.runtimeType == F);
  print(local.runtimeType == F);
  check(top);
  check(local);

  final f = nested;
  print(f<num>.runtimeType == Nested);
  print(f<num>.runtimeType == nested<num>.runtimeType);
}
