// official: Dart 3.14.0 tells these types apart by the order of the names (runtime/vm/object.cc).
typedef F = void Function({int a, int b});
typedef G = void Function({int a, String b});
typedef H = void Function({int a, required int b});

void f({int b = 0, int a = 0}) {}
void g({int a = 0, int b = 0}) {}

void main() {
  print(f.runtimeType == F);
  print(g.runtimeType == F);
  print(f.runtimeType == g.runtimeType);
  print(f.runtimeType.hashCode == (F).hashCode);
  print({F: 1}[f.runtimeType]);
  print(f.runtimeType == G);
  print(f.runtimeType == H);
  print(f is F);
  print(f.runtimeType);
  print(F);
}
