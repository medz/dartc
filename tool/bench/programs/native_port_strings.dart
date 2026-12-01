// Posting a NUL-terminated string to a Dart port, including delivery.
import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

@Native<Pointer<Uint8> Function(Size)>()
external Pointer<Uint8> malloc(int bytes);
@Native<Void Function(Pointer<Void>)>()
external void free(Pointer<Void> buffer);

Future<void> main() async {
  // Two ASCII characters and one of each multibyte width.
  const pattern = [
    97,
    98,
    0xc3,
    0xa9,
    0xe5,
    0xad,
    0x97,
    0xf0,
    0x9f,
    0xa5,
    0x95,
  ];
  final count = 32768 ~/ pattern.length * pattern.length;
  final text = malloc(count + 1);
  for (var i = 0; i < count; i++) {
    text[i] = pattern[i % pattern.length];
  }
  text[count] = 0;
  final object = malloc(48);
  object.cast<Int32>().value = 5; // Dart_CObject_kString.
  (object + 8).cast<Pointer<Uint8>>().value = text;
  final post = NativeApi.postCObject
      .asFunction<int Function(int, Pointer<Dart_CObject>)>();
  final port = ReceivePort(), messages = StreamIterator<Object?>(port);
  final id = port.sendPort.nativePort;
  var total = 0;
  for (var i = 0; i < 96; i++) {
    if (post(id, object.cast()) == 0 || !await messages.moveNext()) {
      throw StateError('The string was not delivered.');
    }
    final message = messages.current as String;
    total += message.length + message.codeUnitAt(message.length - 1);
  }
  await messages.cancel();
  port.close();
  free(object.cast());
  free(text.cast());
  print(total);
}
