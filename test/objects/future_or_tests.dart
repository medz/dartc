// A FutureOr<T> has the values of T and of Future<T>. Only a T that has null,
// or a question mark, gives it null.
// [FutureOr](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L21935-L21961)

import 'dart:async';

typedef Reads = int Function(String);
typedef Makes<T> = T Function();

class Box<T> {
  Makes<T> maker(T value) =>
      () => value;
  bool has(Object? o) => o is FutureOr<Makes<T>>;
}

int size(String s) => s.length;
String name() => 'n';

void main() {
  final values = <Object?>[
    null,
    1,
    size,
    name,
    Box<int>().maker(1),
    Box<num>().maker(1),
    Box<int?>().maker(null),
    Future<int>.value(1),
    Future<int?>.value(1),
    Future<Null>.value(),
    Future<Reads>.value(size),
    Future<Reads?>.value(size),
    Future<Makes<int>>.value(Box<int>().maker(2)),
  ];
  for (final v in values) {
    print(
      [
        v is FutureOr<Reads>,
        v is FutureOr<Reads?>,
        v is FutureOr<Reads>?,
        v is FutureOr<Makes<num>>,
        v is FutureOr<Function>,
        v is FutureOr<int>,
        v is FutureOr<int?>,
        v is FutureOr<int>?,
        v is FutureOr<Null>,
        v is FutureOr<Never>,
        v is FutureOr<Object>,
        v is FutureOr<Object?>,
        v is FutureOr<FutureOr<int?>>,
        Box<int>().has(v),
        Box<num>().has(v),
        Box<Object?>().has(v),
      ].map((b) => b ? 1 : 0).join(),
    );
  }
}
