// main gets as many of the arguments and the message as it takes. A generic
// function that a dynamic call gives no type arguments gets its bounds, which
// have to satisfy themselves.
// [Scripts](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L20965-L20983)
// [Binding actuals](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13319-L13360)

import 'dart:async';

class A<T> {
  X f<X extends Comparable<X>>(X a, X b) => a.compareTo(b) > 0 ? a : b;
  Type g<X extends List<Y>, Y>() => X;
  Type h<X extends T>() => X;
}

Future<int> main(List<Object> args, message, {int n = 3}) async {
  print('$args $message $n');
  scheduleMicrotask(() => print('later'));
  await null;
  dynamic a = A<num>();
  try {
    print(a.f(3, 4));
  } on TypeError {
    print("TE");
  }
  try {
    a.h<String>();
  } on TypeError {
    print("TE");
  }
  print(a.h<int>());
  print(a.g());
  print(a.h());
  return 3;
}
