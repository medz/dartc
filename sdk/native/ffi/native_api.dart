// What C can call of the runtime, and what it knows of ports.
import 'dart:_heap/machine.dart' show load8, load32Signed, store32, store64;
import 'dart:_heap/objects.dart'
    as heap
    show apiNames, apiTable, closeNativePort, newNativePort, postCObject;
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

  @patch
  static Pointer<Void> get initializeApiDLData => Pointer._(_apiData);
}

/// What `Dart_InitializeApiDL` is given: the version of the API, and where
/// the name and the function of each function of it are, until a name that is
/// null.
final int _apiData = _makeApiData();

int _makeApiData() {
  final table = heap.apiTable(), names = heap.apiNames();
  final starts = <int>[];
  for (var at = names; load8(at) != 0; at++) {
    starts.add(at);
    while (load8(at) != 0) {
      at++;
    }
  }
  final data = _mallocBytes(16 + (starts.length + 1) * 16).address;
  if (data == 0) throw OutOfMemoryError();
  store32(data, NativeApi.majorVersion);
  store32(data + 4, NativeApi.minorVersion);
  store64(data + 8, data + 16);
  for (final (i, name) in starts.indexed) {
    final entry = data + 16 + i * 16;
    store64(entry, name);
    store64(entry + 8, table + load32Signed(table + i * 4));
  }
  final end = data + 16 + starts.length * 16;
  store64(end, 0);
  store64(end + 8, 0);
  return data;
}

@patch
extension NativePort on SendPort {
  @patch
  int get nativePort => (this as NativePortHolder).nativePort;
}
