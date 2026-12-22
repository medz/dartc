part of 'ffi.dart';

extension NativePort on SendPort {
  int get nativePort => nativePortOf(this);
}

/// A message to a port that C builds.
// ignore: camel_case_types
final class Dart_CObject() extends Opaque {}

// ignore: camel_case_types
typedef Dart_NativeMessageHandler = Void Function(Int64, Pointer<Dart_CObject>);

// Code that C calls with words, which the static [function] takes and gives.

/// It must not touch an object or a variable, since the thread can be one that
/// no isolate knows.
external int _codeAnywhere<T extends Function>(Function function);

/// It runs in the isolate that the thread is in, and gives 0 if that is none.
external int _codeInIsolate<T extends Function>(Function function);

/// It has an isolate of its own until it returns.
external int _codeOfVisitor<T extends Function>(Function function);

/// What `dart_api_dl.h` needs from the program.
abstract final class NativeApi() {
  static int get majorVersion => 2;
  static int get minorVersion => 7;

  static Pointer<NativeFunction<Int8 Function(Int64, Pointer<Dart_CObject>)>>
  get postCObject => ._(_codeAnywhere<_Take2>(internal.postCObject));

  static Pointer<
    NativeFunction<
      Int64 Function(
        Pointer<Uint8>,
        Pointer<NativeFunction<Dart_NativeMessageHandler>>,
        Int8,
      )
    >
  >
  get newNativePort => ._(_codeOfVisitor<_Take3>(openNativePort));

  static Pointer<NativeFunction<Int8 Function(Int64)>> get closeNativePort =>
      ._(_codeOfVisitor<_Take1>(internal.closeNativePort));

  static Pointer<Void> get initializeApiDLData => _apiData;
}
