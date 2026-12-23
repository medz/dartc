/// A record has the type FutureOr<T> [where it has the type T](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/subtyping.md#L130-L256),
/// although not every record has it.
library;

import 'dart:async';

Future<void> main() async {
  print((await Future<(num,)>.value((1.5,))).$1);
  print(await Future<()>.value(()) == ());
  print((await Future<Record>.value((2, 'a'))) == (2, 'a'));
  print(first((3, 'b')));
  print(first((4.5, 'c')));
  print(first(Future.value((5, 'd'))));
  print(first((6,)));
}

/// What [value] holds first, if it is a pair here and now.
Object? first(Object value) {
  if (value is FutureOr<(num, String)>) {
    return value is (num, String) ? value.$1 : 'later';
  }
  return 'other';
}
