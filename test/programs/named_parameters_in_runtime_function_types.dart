// official: Dart 3.14.0 tells function types apart by the order of named parameters (#60).
typedef AB = void Function({int? a, int? b});
typedef BA = void Function({int? b, int? a});
void ba({int? b, int? a}) {}
void ab({int? a, int? b}) {}
void requiredB({required int b, String? a}) {}
void mixed(num value, {required String z, bool? a}) {}

class C {
  void ba({int? b, int? a}) {}
}

void main() {
  final first = ba.runtimeType, second = ab.runtimeType;
  // dartc's display choice for this declaration (#33). Type.toString has
  // no language-wide format. Compare Type objects for #60 below.
  print(first);
  print(first == second);
  print(C().ba.runtimeType == first);
  print({first: 1, second: 2}[C().ba.runtimeType]);
  print(AB == BA);
  print(first == BA);
  print(second == BA);
  Object f = ba;
  print(f is AB);
  print(f is void Function({int? b}));
  print(f is void Function({int? c}));
  f = mixed;
  print(f is void Function(int, {bool? a, required String z}));
  print(f is void Function(int, {bool? a}));
  f = requiredB;
  print(f is void Function({String? a, required int b}));
  print(f is void Function({String? a, int b}));
  print(f is void Function({required num b}));
}
