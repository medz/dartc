part of 'ffi.dart';

extension NativePort on SendPort {
  external int get nativePort;
}

/// A message to a port that C builds.
// ignore: camel_case_types
final class Dart_CObject() extends Opaque {}

// ignore: camel_case_types
typedef Dart_NativeMessageHandler = Void Function(Int64, Pointer<Dart_CObject>);

/// What `dart_api_dl.h` needs from the program.
abstract final class NativeApi() {
  external static int get majorVersion;
  external static int get minorVersion;

  external static Pointer<
    NativeFunction<Int8 Function(Int64, Pointer<Dart_CObject>)>
  >
  get postCObject;

  external static Pointer<
    NativeFunction<
      Int64 Function(
        Pointer<Uint8>,
        Pointer<NativeFunction<Dart_NativeMessageHandler>>,
        Int8,
      )
    >
  >
  get newNativePort;

  external static Pointer<NativeFunction<Int8 Function(Int64)>>
  get closeNativePort;

  external static Pointer<Void> get initializeApiDLData;
}
