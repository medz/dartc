// official: Dart 3.14.0 tells function types apart by the order of named parameters (#60).
typedef F = void Function<T>({T? a, T? z});
void top<T>({T? z, T? a}) {}
void nested<T>({void Function<U extends T>(U, T)? z, T? a}) {}
void check(F f) {
  final type = f<int>.runtimeType;
  print(type);
  print(type == top<int>.runtimeType);
}

void main() {
  void local<T>({T? z, T? a}) {}
  print(top.runtimeType);
  print(local.runtimeType);
  check(top);

  check(local);

  final f = nested;
  print(f<num>.runtimeType);
  print(f<num>.runtimeType == nested<num>.runtimeType);
}
