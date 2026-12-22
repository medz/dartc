part of 'ffi.dart';

extension NativeFunctionPointer<NF extends Function>
    on Pointer<NativeFunction<NF>> {
  DF asFunction<DF extends Function>({bool isLeaf = false}) =>
      _function<NF, DF>(address, isLeaf);
}

/// The function of C at [address] with the type [T] there and [F] here.
external F _function<T extends Function, F extends Function>(
  int address,
  bool isLeaf,
);

/// A function of C that calls one of the program.
abstract final class NativeCallable<T extends Function> {
  external factory isolateLocal(Function callback, {Object? exceptionalReturn});

  external factory isolateGroupBound(
    Function callback, {
    Object? exceptionalReturn,
  });

  external factory listener(Function callback);

  Pointer<NativeFunction<T>> get nativeFunction;
  void close();
  external bool get keepIsolateAlive;
  external set keepIsolateAlive(bool value);
}

/// Binds an external declaration to a symbol of C.
final class const Native<T>({
  final String? assetId,
  final bool isLeaf = false,
  final String? symbol,
}) {
  external static Pointer<T> addressOf<T extends NativeType>(Object native);
}

/// The asset of the external functions of a library.
final class const DefaultAsset(final String id);

/// Names the type of C that a Dart type stands for.
final class const DartRepresentationOf(String nativeType);
