// A value whose class is only known when the program runs is an instance of a
// generic type if the type arguments that its own class gives that type are
// subtypes of the wanted ones.
// [Type test](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L17790-L17830)

class Box<T> {}

class Named<T> extends Box<T> {}

class Counted extends Box<int> {}

class Pair<A, B> implements Box<B> {}

class Nested<T> extends Box<List<T>> {}

Future<void> idle() async {}

void main() {
  final List<dynamic> values = [
    Box<int>(),
    Box<String>(),
    Named<int>(),
    Named<double>(),
    Counted(),
    Pair<String, int>(),
    Pair<int, String>(),
    Nested<int>(),
    Nested<String>(),
    <String, dynamic>{},
    <String, int>{},
    <int, String>{},
    <int>[],
    <num>[],
    'text',
    1,
    null,
  ];
  for (final value in values) {
    print(
      [
        value is Box<int>,
        value is Box<num>,
        value is Box<String>,
        value is Box<Object?>,
        value is Box<List<int>>,
        value is Box<List<Object>>,
        value is Named<num>,
        value is Pair<Object, int>,
        value is Map<String, dynamic>,
        value is Map<String, int>,
        value is Map<Object, Object>,
        value is List<int>,
        value is List<num>,
        value is Iterable<num>,
      ].map((b) => b ? 1 : 0).join(),
    );
  }
  idle();
}
