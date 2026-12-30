// A type variable whose bound is `dynamic` is dynamic bounded: a member that
// it does not have can be named, and the object of the run answers.
// https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13128-L13135

import 'dart:typed_data';

mixin Sized {
  int size = 6;
}

class Mixed with Sized {}

class Box {
  int size = 3;
  int operator [](int i) => size + i;
  void operator []=(int i, int n) => size = i + n;
  int twice(int n) => 2 * n;
}

int read<T extends dynamic>(T value) => value.size as int;

int write<T extends dynamic>(T value) {
  value.size = 7;
  value.size += 2;
  value.size++;
  --value.size;
  return value.size as int;
}

dynamic element<T extends dynamic>(T value) {
  value[1] = 4;
  return value[0];
}

dynamic tearOff<T extends dynamic>(T value) => value.twice;

dynamic nullAwareWrite<T extends dynamic>(T? value) {
  value?.size = 8;
  value?.size += 1;
  return value?.size;
}

dynamic cascade<T extends dynamic>(T value) {
  value
    ..size = 5
    ..size += 1;
  return value.size;
}

/// An extension does not apply to a dynamic bounded receiver.
extension on Object? {
  int get size => 42;
}

dynamic at<T extends dynamic>(T value) => value[0];

void put<T extends dynamic>(T value) {
  value[0] = 1;
}

dynamic orNull<T extends dynamic>(T? value) => value?.size;

dynamic chained<U extends dynamic, T extends U>(T value) => value.size;

class Holder<T extends dynamic>(final T value) {
  dynamic read() => value.size;
}

dynamic even<T extends dynamic>(T value) => value.isEven;

dynamic length<T extends dynamic>(T value) => value.length;

dynamic field<T extends dynamic>(T value) => value.a;

void absent(void Function() run) {
  try {
    run();
  } on NoSuchMethodError {
    print('absent');
  }
}

void main() {
  print(read(Box()));
  print(write(Box()));
  print(element(Box()));
  print(element([1, 2]));
  print(element(Uint8List(2)));
  print(nullAwareWrite(Box()));
  print(nullAwareWrite<Box>(null));
  print(cascade(Box()));
  print(read(Mixed()));
  print((tearOff(Box()) as Function)(5));
  print(orNull(Box()));
  print(orNull<Box>(null));
  print(chained<Box, Box>(Box()));
  print(Holder(Box()).read());
  print(even(4));
  print(length('four'));
  print(length([1, 2]));
  print(field((a: 9)));
  absent(() => read(3));
  absent(() => write('text'));
  absent(() => read(null));
  absent(() => at(3));
  absent(() => at(true));
  absent(() => at((1, 2)));
  absent(() => at<Null>(null));
  absent(() => put(3));
  absent(() => put(true));
  absent(() => put((1, 2)));
  absent(() => put<Null>(null));
}
