// Nothing here makes a type at run time, so the program has the texts of those
// that it names and no code that describes others.
typedef Named = void Function({int b, int a});
typedef Generic = T Function<T extends num>(T);
typedef Choice = (int, {E right});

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
  // The fields vary independently. The nullable field types describe
  // the expression, but each record has one of four closed types.
  for (var i = 0; i < 4; i++) {
    final value = (i.isOdd ? i : null, right: i < 2 ? E.x : null);
    final type = value.runtimeType;
    print('$type ${type == Choice}');
  }
}
