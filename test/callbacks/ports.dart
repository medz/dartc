import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

typedef Post = Int8 Function(Int64, Pointer<Dart_CObject>);
typedef PostAddress = Pointer<NativeFunction<Post>>;

final host = DynamicLibrary.open('./host');

/// C sends each kind of object from a thread of its own.
Future<void> receive() async {
  final port = ReceivePort();
  final id = port.sendPort.nativePort;
  print(id == port.sendPort.nativePort);
  host.lookupFunction<
    Void Function(PostAddress, Int64),
    void Function(PostAddress, int)
  >('post_all')(NativeApi.postCObject, id);
  final message = await port.first as List<Object?>;
  print(message.sublist(0, 6));
  print(message[6] is Uint16List && message[7] is Uint8List);
  print([message[6], message[7], message[8] == port.sendPort]);
  print(host.lookupFunction<Int64 Function(), int Function()>('given_back')());
}

/// A handler of C gets what the program sends.
Future<void> send() async {
  host.lookupFunction<Void Function(PostAddress), void Function(PostAddress)>(
    'reply_with',
  )(NativeApi.postCObject);
  final open = NativeApi.newNativePort
      .asFunction<
        int Function(
          Pointer<Uint8>,
          Pointer<NativeFunction<Dart_NativeMessageHandler>>,
          int,
        )
      >();
  final close = NativeApi.closeNativePort.asFunction<int Function(int)>();
  final native = open(nullptr, host.lookup('add_up'), 0);
  final answer = ReceivePort();
  final target = await portOf(native);
  target.send([
    answer.sendPort,
    true,
    3,
    1 << 40,
    0.25,
    'four',
    Int32List(5),
    Object(),
  ]);
  print(await answer.first == (1 << 40) + 1 + 3 + 0.25 + 4 + 5);
  print([close(native), close(native), close(0)]);
}

/// The port that C knows as [id].
Future<SendPort> portOf(int id) async {
  final port = ReceivePort();
  host.lookupFunction<
    Void Function(PostAddress, Int64, Int64),
    void Function(PostAddress, int, int)
  >('introduce')(NativeApi.postCObject, port.sendPort.nativePort, id);
  return await port.first as SendPort;
}

Future<void> main() async {
  print(NativeApi.majorVersion);
  await receive();
  await send();
}
