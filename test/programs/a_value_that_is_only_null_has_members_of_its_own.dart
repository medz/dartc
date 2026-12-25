// A variable takes the type `Never?` from its initializer, so extensions apply
// to it. Only one that starts with a `Null` is dynamic.
// [Local variables](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L775-L777)
extension on Object? {
  String get name => 'extension';
  int operator +(int other) => other;
}

extension<T> on T {
  Type type() => T;
}

Object? call(Object? Function() function) => function();

var calls = 0;
int next() => ++calls;

void main() {
  final fromEmpty = <Never>[].firstOrNull;
  print((fromEmpty.name, fromEmpty + 1, fromEmpty.type()));
  final fromElement = <Never?>[null].first;
  print(fromElement.name);

  // What follows `?.` has the type `Never` here and does not run.
  Null none = null;
  Never? never = null;
  print(call(() => none?.member()));
  print(call(() => never?.member()));
  print(call(() => none?.member(next()).other[next()]));
  print(call(() => never?.member(next()).other[next()]));
  print(call(() => none?.member() ?? 5));
  print([none?.member(), never?.toString()]);
  print(calls);
}
