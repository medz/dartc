/// Views of unlike elements share the code of `every`, which passes the test
/// of one view on. No element of another type gets to that test, because a
/// `bool Function(Pattern)` is [no subtype](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/subtyping.md#L130-L256)
/// of a `bool Function(int)`.
void main() {
  View<Pattern> patterns = View({RegExp('b.'), 'c'});
  print(patterns.every((p) => 'abc'.contains(p)));
  patterns = View<String>({'d'});
  print(patterns.every((p) => 'abc'.contains(p)));

  View<Comparable<Object>> ordered = View<Comparable<Object>>({'a', 2});
  print(ordered.every((c) => c.compareTo(c) == 0));
  ordered = View<String>({'b'});
  print(ordered.every((c) => c.compareTo('a') == 0));

  View<Any> wrapped = View<Any>({Any(1), Any('b')});
  print(wrapped.every((w) => w.text.length == 1));

  print(View<int>({1, 2}).every((i) => i.isOdd));
  print(View<double>({1.5}).every((d) => d > 1));
  print(View<num>({1, 2.5}).every((n) => n > 1));
  print(View<bool>({true}).every((b) => b));
  print(View<(int, String)>({(1, 'a')}).every((r) => r.$1 == 1));
  print(View<Null>({null}).every((n) => n == null));
  print(View<int?>({1, null}).every((i) => i == 1));
}

extension type const Any(final Object value) {
  String get text => '$value';
}

abstract class Forwarding<E> {
  Iterable<E> get _elements;
  bool every(bool Function(E) test) => _elements.every(test);
}

class View<E>(@override final Set<E> _elements) extends Forwarding<E>;
