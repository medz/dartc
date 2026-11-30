// What C can call of the runtime, and what it knows of ports.
import 'dart:_heap/objects.dart'
    as heap
    show closeNativePort, newNativePort, postCObject;
import 'dart:_internal' show NativePortHolder;
import 'dart:isolate' show SendPort;

@patch
abstract final class NativeApi {
  /// The version of that API that the official runtime has.
  @patch
  static int get majorVersion => 2;

  @patch
  static int get minorVersion => 7;

  @patch
  static Pointer<NativeFunction<Int8 Function(Int64, Pointer<Dart_CObject>)>>
  get postCObject => Pointer._(heap.postCObject());

  /// It runs the handler of each port on a thread of its own, one message
  /// after the other, also if they could be handled at the same time.
  @patch
  static Pointer<
    NativeFunction<
      Int64 Function(
        Pointer<Uint8>,
        Pointer<NativeFunction<Dart_NativeMessageHandler>>,
        Int8,
      )
    >
  >
  get newNativePort => Pointer._(heap.newNativePort());

  @patch
  static Pointer<NativeFunction<Int8 Function(Int64)>> get closeNativePort =>
      Pointer._(heap.closeNativePort());
}

@patch
extension NativePort on SendPort {
  @patch
  int get nativePort => (this as NativePortHolder).nativePort;
}
