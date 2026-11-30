// What C can call of the runtime, and what it knows of ports.
import 'dart:_heap/objects.dart' as heap show postCObject;
import 'dart:_internal' show NativePortHolder;
import 'dart:isolate' show SendPort;

// Functions of the API of the official runtime for libraries that are loaded,
// other than `Dart_PostCObject`, have no body, so programs that use them are
// refused.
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
}

@patch
extension NativePort on SendPort {
  @patch
  int get nativePort => (this as NativePortHolder).nativePort;
}
