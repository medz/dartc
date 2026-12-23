// A constant tear-off through an alias that is not a proper rename has the type
// parameters of the alias.
// [Tearing off constructors from type aliases](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.15/constructor-tearoffs/feature-specification.md#L178)

typedef NumList<T extends num> = List<T>;
typedef Sw<A, B> = Map<B, A>;

class P<X, Y> {
  final X x;
  final Y y;
  P(this.x, this.y);
}

typedef Q<A, B> = P<B, A>;
const f = NumList.filled;
const g = (NumList.filled)<int>;
const h = Q.new;
const i = (Q.new)<int, String>;
const List<int> Function(int, int) k = NumList.filled;
void main() {
  print(f(2, 1.5));
  print(f<int>(2, 3));
  print(g(1, 2));
  print(h(1, 'a').runtimeType);
  print(i('a', 1).runtimeType);
  print(k(2, 9));
  print(identical(f, NumList.filled));
  print(f == List.filled);
  print(identical(h, Q.new));
  print(identical(k, List<int>.filled));
  print(const [f, h].length);
  print(f is List<T> Function<T extends num>(int, T, {bool growable}));
}
