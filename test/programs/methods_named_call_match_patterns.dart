/// Where a pattern needs a function, an object that is written there gives its
/// method `call`, and a generic function gets its type arguments.
/// [Patterns](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L1688-L1716)
library;

class Next {
  int call(int value) => value + 1;
}

class Same {
  T call<T>(T value) => value;
}

extension type Sum(int first) {
  int call(int second) => first + second;
}

T same<T>(T value) => value;
int next(int value) => value + 1;

const int Function(int) sameInt = same;
const String Function(String) sameText = same;
const Object text = 'text', target = next;

void main() {
  var (int Function(int) a) = Next();
  int Function(int) b;
  (b) = Next();
  final (Function c, d: int Function(int)? d) = (Next(), d: Next());
  var [int Function(int) e] = [Same()];
  final (int Function(int) f) = Sum(10);
  print([
    a(1),
    b(2),
    Function.apply(c, [3]),
    d!(4),
    e(5),
    f(6),
  ]);
  (b, d: e) = (next, d: Same());
  print([b(1), e(2)]);
  for (var (int Function(int) each) in [Next(), Next()]) {
    print(each(0));
  }
  for (final Function function in [sameInt, next, sameText]) {
    print(switch (function) {
      const (same<int>) => 'int',
      sameText => 'text',
      _ => 'other',
    });
  }
  print(switch (sameInt) {
    next => 1,
    same => 2,
    _ => 3,
  });
  print(switch (next) {
    text => 1,
    target => 2,
    _ => 3,
  });
}
