// Types with one normal form are one type at run time, and an extension type
// is its representation. So constants that differ in no more are identical.
// [Constants](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L1293-L1301)

import 'dart:async';

extension type const ET(int v) {}

class C<T> {
  const C();
}

void main() {
  print(identical(const <ET>[], const <int>[]));
  print(identical(const C<ET>(), const C<int>()));
  print(identical(const {ET(1): 2}, const {1: 2}));
  print(identical(const <FutureOr<Object>>{1}, const <Object>{1}));
  List<FutureOr<Object>> l = [1];
  List<Object> m = l;
  m.add('a');
  print(l);
  print(C<FutureOr<Object>>().runtimeType == C<Object>().runtimeType);
}
