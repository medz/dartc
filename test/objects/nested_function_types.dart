// The type of a generic function is the same type wherever it stands, also in
// the type of another one that only a run makes.
// [Type objects](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L21377-L21381)
typedef Inner = void Function<X extends num>(X);
typedef Outer<T> = S Function<S>(S, T);

Type of<T>() => T;

/// [Outer] of lists in lists, [depth] of them.
Type made<T>(int depth) =>
    depth == 0 ? of<Outer<T>>() : made<List<T>>(depth - 1);

bool isMade<T>(Object? o, int depth) =>
    depth == 0 ? o is Outer<T> : isMade<List<T>>(o, depth - 1);

void main() {
  final depth = [0].length;
  final Object f = <S>(S s, List<Inner> functions) => s;
  final type = made<Inner>(depth);
  print(type);
  print(type == of<Outer<List<Inner>>>());
  print(type == f.runtimeType);
  print(type.hashCode == f.runtimeType.hashCode);
  print(isMade<Inner>(f, depth));
  print(isMade<int>(f, depth));
  print(made<int>(depth));
}
