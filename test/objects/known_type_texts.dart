// Nothing here makes a type at run time, so the program has the texts of those
// that it names and no code that describes others.
typedef Named = void Function({int b, int a});
typedef Generic = T Function<T extends num>(T);

class A<T> {}

enum E { x }

void named({int? b, int? a}) {}

void main() {
  print(int);
  print(E);
  print(Named);
  print(Generic);
  print(A<String?>);
  print(List<Named>);
  print(Map<String, List<(int, {String a})>>);
  print(named.runtimeType);
  print('${A<int?>} ${(Named).toString()}');
}
