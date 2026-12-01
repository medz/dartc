class C<T> {}

typedef Alias<X, Y> = C<X>;
typedef Narrow<X extends num> = C<X>;
typedef Rename<X> = C<X>;
typedef Nested<X> = C<List<X>>;

class Recursive<T extends Comparable<T>> {}

typedef Same<X extends Comparable<X>> = Recursive<X>;

class Bound<T extends Object?> {}

typedef Equivalent<X extends dynamic> = Bound<X>;

void main() {
  const make = Alias.new;
  final Object value = make;

  print(value is C<X> Function<X, Y>()); // expect: true
  final specializedLater = make<int, String>;
  print(specializedLater == C<int>.new); // expect: false
  print(identical(Alias<int, String>.new, C<int>.new)); // expect: true
  print(Alias<int, String>.new == C<int>.new); // expect: true
  final Object narrow = Narrow.new;
  print((
    narrow is C<T> Function<T extends num>(),
    Narrow.new == C.new,
  )); // expect: (true, false)
  print(Rename.new == C.new); // expect: true
  print(identical(Rename.new, C.new)); // expect: true
  print(make<int, String>() is C<int>); // expect: true
  final n = Narrow.new;
  print(Nested.new == C.new); // expect: false
  print(identical(Same.new, Recursive.new)); // expect: true
  final dynamic proper = Equivalent.new;
  print((identical(proper, Bound.new), proper().runtimeType)); // expect: (true, Bound<Object?>)
  print(n<int>().runtimeType); // expect: C<int>
}
