part of 'ffi.dart';

extension NativePort on SendPort {
  int get nativePort => nativePortOf(this);
}

/// A message to a port that C builds.
// ignore: camel_case_types
final class Dart_CObject() extends Opaque {}

// ignore: camel_case_types
typedef Dart_NativeMessageHandler = Void Function(Int64, Pointer<Dart_CObject>);

/// A function of C that calls [function] with the words that it gets. It must
/// not touch an object or a variable, since the thread can be one that no
/// isolate knows.
external Pointer<NativeFunction<T>> _onAnyThread<T extends Function>(
  Function function,
);

/// As [_onAnyThread] for any [function], which has an isolate of its own until
/// it returns.
external Pointer<NativeFunction<T>> _asVisitor<T extends Function>(
  Function function,
);

/// What `dart_api_dl.h` needs from the program.
abstract final class NativeApi() {
  static int get majorVersion => 2;
  static int get minorVersion => 7;

  static Pointer<NativeFunction<Int8 Function(Int64, Pointer<Dart_CObject>)>>
  get postCObject => _onAnyThread(internal.postCObject);

  static Pointer<
    NativeFunction<
      Int64 Function(
        Pointer<Uint8>,
        Pointer<NativeFunction<Dart_NativeMessageHandler>>,
        Int8,
      )
    >
  >
  get newNativePort => _asVisitor(openNativePort);

  static Pointer<NativeFunction<Int8 Function(Int64)>> get closeNativePort =>
      _asVisitor(internal.closeNativePort);

  external static Pointer<Void> get initializeApiDLData;
}
