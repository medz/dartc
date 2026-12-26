// The name of a class before ?. is no value, and a method torn off from null
// is null.
// [Null shorting](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L1446-L1510)

class C {
  static int? v;
  static int n = 1;
  static int f(int x) => x + n;
  static C? make() => null;
  int g<T extends int>(T x) => x;
}

void main() {
  C?.v ??= 3;
  print(C?.v);
  C?.n += 2;
  print(C?.n);
  C?.n++;
  print(C.n);
  print(C?.f(2));
  C? c = C.make();
  int Function(int)? t = c?.g;
  print(t);
  c = C();
  t = c?.g;
  print(t?.call(4));
}
