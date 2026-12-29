import 'dart:ffi';

/// Objects of classes with a bound like this are alike, whatever makes them.
final class Call<T extends Function>(final int id) {
  @override
  String toString() => 'Call<$T> $id';
}

Call<T Function()> open<T>(int id) => Call<T Function()>(id);
Call<T> narrow<S extends Function, T extends S>(int id) => Call<T>(id);
Call<T> given<T extends Function>(int id) => Call<T>(id);

Pointer<T> at<S extends NativeType, T extends S>(int address) =>
    Pointer<T>.fromAddress(address);
Pointer<NativeFunction<T Function()>> code<T>(int address) =>
    Pointer<NativeFunction<T Function()>>.fromAddress(address);
Pointer<T> cast<S extends NativeType, T extends S>(Pointer<S> from) =>
    from.cast<T>();

void main() {
  print([open<String>(1), open<int>(2), open<List<int>>(3)]);
  print([narrow<Function, int Function()>(4), given<void Function(int)>(5)]);
  final Object some = open<String>(6);
  print([some is Call<String Function()>, some is Call<int Function()>]);
  print([some is Call<Object Function()>, some is Call<Object Function(int)>]);
  print([at<NativeType, Int8>(16), at<Int32, Int32>(32).address]);
  print([code<Void>(48), code<Int32>(64).address]);
  print(cast<NativeType, Int8>(Pointer<Int8>.fromAddress(80)));
  print(Pointer<Int8>.fromAddress(96) == at<NativeType, Int8>(96));
}
