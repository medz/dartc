import 'dart:ffi';
import 'dart:isolate';

typedef _Post = NativeFunction<Int8 Function(Int64, Pointer<Dart_CObject>)>;

void _receiver(String library) {
  final port = RawReceivePort((_) => throw StateError('unexpected dispatch'));
  final post = DynamicLibrary.open(library)
      .lookupFunction<
        Int32 Function(Int64, Pointer<_Post>),
        int Function(int, Pointer<_Post>)
      >('post_before_exit');
  if (post(port.sendPort.nativePort, NativeApi.postCObject) != 1) {
    throw StateError('post to registered port failed');
  }
  // The sender has joined. Exit with its message still in the inbox.
  Isolate.exit();
}

Future<void> main(List<String> args) async {
  final library = args.single;
  final exit = ReceivePort();
  await Isolate.spawn(
    _receiver,
    library,
    onError: exit.sendPort,
    onExit: exit.sendPort,
  );
  final signal = await exit.first;
  if (signal != null) throw StateError('receiver failed: $signal');
  final lib = DynamicLibrary.open(library);
  final latePost = lib.lookupFunction<Int32 Function(), int Function()>(
    'post_after_exit',
  );
  final released = lib.lookupFunction<Int32 Function(), int Function()>(
    'release_count',
  );
  print('closed post=${latePost()}, releases=${released()}');
}
