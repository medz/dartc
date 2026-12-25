/// Null has the type FutureOr<T> [only where it has the type T](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/subtyping.md#L130-L256),
/// also where the static type is a nullable FutureOr<T>.
library;

import 'dart:async';

bool isInt(FutureOr<int>? value) => value is FutureOr<int>;
bool isNum(FutureOr<int>? value) => value is FutureOr<num>;
bool matches(FutureOr<int>? value) => switch (value) {
  FutureOr<int>() => true,
  _ => false,
};
bool isOwn<T>(FutureOr<T>? value) => value is FutureOr<T>;
bool isOther<T, S>(FutureOr<T>? value) => value is FutureOr<S>;
FutureOr<T> cast<T>([FutureOr<T>? value]) => value as FutureOr<T>;

String casts<T>([FutureOr<T>? value]) {
  try {
    return '${cast<T>(value)}';
  } on TypeError {
    return 'TypeError';
  }
}

String completes<T>([FutureOr<T>? value]) {
  try {
    Completer<T>().complete(value);
    return 'completed';
  } on TypeError {
    return 'TypeError';
  }
}

void main() {
  // The functions for these type arguments share their code.
  Completer<void>().complete();
  Completer().complete();
  Completer<Object?>().complete();
  cast<void>();
  cast<Object?>();
  cast<dynamic>();
  for (final value in [null, 1]) {
    print([isInt(value), isNum(value), matches(value)]);
    print([
      isOwn<int>(value),
      isOwn<num>(value),
      isOwn<Object>(value),
      isOwn<int?>(value),
      isOwn<Object?>(value),
      isOwn<void>(value),
      isOwn<Null>(null),
    ]);
    print([isOther<int, num>(value), isOther<int, num?>(value)]);
    print([casts<int>(value), casts<Object>(value), casts<int?>(value)]);
    print([completes<int>(value), completes<int?>(value)]);
  }
  final future = Future.value(2);
  print([isInt(future), isNum(future), matches(future)]);
  print([isOwn<int>(future), isOwn<int?>(future), isOwn<Object?>(future)]);
  print([casts<String>(), casts<String?>(), casts<String>('text')]);
}
