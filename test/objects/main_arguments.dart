// main gets as many of the arguments and the message as it takes. A generic
// function that a dynamic call gives no type arguments gets its bounds, which
// have to satisfy themselves.
// [Scripts](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20963-L20981)
// [Binding actuals](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13317-L13358)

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
