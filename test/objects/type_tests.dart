// An object has a type if its class is a subtype, with the type arguments
// that the class passes on. A FutureOr<T> is a T or a Future<T>.
// [Type test](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L17791-L17835)
// [FutureOr](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L21931-L21957)

import 'dart:async';

class A<T> {}

class B<T> extends A<List<T>> {}

class D implements Comparable<D> {
  int compareTo(D o) => 0;
}

bool isT<T>(Object? o) => o is T;
T as<T>(Object? o) => o as T;
FutureOr<int> f(int x) => x;
void main() {
  Object? o = 1;
  print(o is FutureOr<int>);
  print(o is FutureOr<String>);
  print(isT<FutureOr<num>>(3));
  print(isT<FutureOr<num>>('a'));
  print(isT<int?>(null));
  print(isT<int>(null));
  print(isT<Object>(null));
  print(isT<dynamic>(null));
  print(isT<Null>(null));
  print(isT<Never>(null));
  print(isT<void>(3));
  print(isT<num>(2.5));
  print(isT<double>(2));
  print(isT<Comparable<num>>(2));
  print(isT<Comparable<String>>('x'));
  print(isT<Comparable<int>>('x'));
  print(isT<Pattern>('x'));
  print(isT<Comparable<dynamic>>(D()));
  print(isT<Comparable<D>>(D()));
  print(isT<Comparable<int>>(D()));
  print(isT<A<List<int>>>(B<int>()));
  print(isT<A<List<num>>>(B<int>()));
  print(isT<A<List<String>>>(B<int>()));
  print(isT<A<Iterable<num>>>(B<int>()));
  print(isT<List<int>>([1]));
  print(isT<List<num>>([1]));
  print(isT<List<int>>(<num>[1]));
  print(isT<Iterable<Object?>>([1]));
  print(isT<Map<int, Object>>({1: 'a'}));
  print(isT<Set<int>>({1}));
  print(isT<(int, String)>((1, 'x')));
  print(isT<(num, Object)>((1, 'x')));
  print(isT<(int,)>((1, 'x')));
  print(isT<({int a})>((a: 3)));
  print(isT<Record>((1, 2)));
  print(isT<FutureOr<(num, String)>>((1, 'x')));
  print(isT<FutureOr<(num, String)>>((1, 2)));
  print(isT<A<A<int>>>(A<A<int>>()));
  print(isT<A<A<num>>>(A<A<int>>()));
  print(isT<A<A<int>>>(A<A<num>>()));
  try {
    as<int>('x');
  } on TypeError {
    print('TE');
  }
  try {
    as<A<int>>(A<String>());
  } on TypeError {
    print('TE');
  }
  try {
    as<int>(null);
  } on TypeError {
    print('TE');
  }
  print(as<int?>(null));
  print(as<num>(4));
  print(f(3));
  print(isT<Type>(int));
  print(isT<Symbol>(#a));
  print(isT<Enum>(1));
  print(isT<bool>(true));
  print(isT<Object?>(null));
  Comparable c = 3;
  print(c.compareTo(4));
  c = 'a';
  print(c.compareTo('b'));
  Pattern p = 'b';
  print('abc'.indexOf(p));
  print(p.allMatches('abab').length);
  FutureOr<int> z = 4;
  if (z is int) print(z + 1);
  final values = [null, 1, true, 1.5, 'a', '\u{100}', (1,), main, D()];
  for (final test in [
    isT<Object>,
    isT<num>,
    isT<bool?>,
    isT<String>,
    isT<Record>,
    isT<Function>,
    isT<Comparable<D>>,
  ]) {
    print(values.map(test).map((has) => has ? 1 : 0).join());
  }
}
