/// Posting from C to ports of Dart.
const portsC = r'''
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct CObject {
  int32_t type;
  union {
    int8_t as_bool;
    int32_t as_int32;
    int64_t as_int64;
    double as_double;
    const char* as_string;
    struct { int64_t id; int64_t origin_id; } as_send_port;
    struct { int64_t id; } as_capability;
    struct { intptr_t length; struct CObject** values; } as_array;
    struct { int32_t type; intptr_t length; const uint8_t* values; } as_typed_data;
    struct {
      int32_t type;
      intptr_t length;
      uint8_t* data;
      void* peer;
      void (*callback)(void*, void*);
    } as_external_typed_data;
    struct { intptr_t ptr; intptr_t size; void (*callback)(void*, void*); } as_native_pointer;
  } value;
} CObject;

typedef int8_t (*Post)(int64_t, CObject*);

static Post post;
void setPost(Post function) { post = function; }

// When it is called depends on the collector.
static void finalize(void* data, void* peer) { free(peer); }

static int8_t postInt(int64_t port, int64_t value) {
  CObject object = {.type = 3, .value.as_int64 = value};
  return post(port, &object);
}

int8_t postText(int64_t port, const char* text) {
  CObject object = {.type = 5, .value.as_string = text};
  return post(port, &object);
}

// An array with the same text twice, numbers, bytes, itself, and others.
int8_t postMany(int64_t port, int64_t other) {
  CObject text = {.type = 5, .value.as_string = "h\xc3\xa9 \xf0\x9f\x98\x80"};
  CObject none = {.type = 0}, yes = {.type = 1, .value.as_bool = 1};
  CObject small = {.type = 2, .value.as_int32 = -7};
  CObject half = {.type = 4, .value.as_double = 0.5};
  static const int16_t shorts[] = {1, -2, 300};
  CObject bytes = {.type = 7, .value.as_typed_data = {4, 3, (const uint8_t*)shorts}};
  uint8_t* owned = malloc(4);
  memcpy(owned, "\x01\x02\x03\x04", 4);
  CObject external = {.type = 8};
  external.value.as_external_typed_data.type = 2;
  external.value.as_external_typed_data.length = 4;
  external.value.as_external_typed_data.data = owned;
  external.value.as_external_typed_data.peer = owned;
  external.value.as_external_typed_data.callback = finalize;
  CObject send = {.type = 9, .value.as_send_port = {other, 0}};
  CObject capability = {.type = 10, .value.as_capability = {42}};
  CObject pointer = {.type = 11, .value.as_native_pointer = {1234, 0, 0}};
  CObject array = {.type = 6};
  CObject* values[] = {&text, &text, &none, &yes, &small, &half, &bytes,
                       &external, &send, &capability, &pointer, &array};
  array.value.as_array.length = 12;
  array.value.as_array.values = values;
  int8_t posted = post(port, &array);
  // What was posted is as it was.
  return posted && array.type == 6 && text.type == 5 && values[0] == &text;
}

// What cannot be posted.
int postBad(int64_t port) {
  CObject bad = {.type = 5, .value.as_string = "\xc0\x80"};
  CObject unsupported = {.type = 12};
  CObject* values[] = {&unsupported};
  CObject array = {.type = 6, .value.as_array = {1, values}};
  CObject data = {.type = 7, .value.as_typed_data = {0, 1, (const uint8_t*)""}};
  return post(port, &bad) + post(port, &array) + post(port, &data) +
         postInt(port + 1, 1);
}

static void* run(void* argument) {
  int64_t port = (int64_t)(intptr_t)argument;
  for (int i = 0; i < 100; i++) postInt(port, i);
  postText(port, "done");
  return NULL;
}

void postInThread(int64_t port) {
  pthread_t thread;
  pthread_create(&thread, NULL, run, (void*)(intptr_t)port);
  pthread_detach(thread);
}

// A native port that posts what it is given to another port.
static int64_t reply;
static void echo(int64_t port, CObject* message) { post(reply, message); }
typedef int64_t (*NewPort)(const char*, void (*)(int64_t, CObject*), int8_t);
int64_t makeEcho(NewPort make, int64_t to) {
  reply = to;
  return make("echo", echo, 0);
}

int8_t postPort(int64_t to, int64_t port) {
  CObject object = {.type = 9, .value.as_send_port = {port, 0}};
  return post(to, &object);
}

// Posts what is not delivered, whose finalizer is called anyway.
int8_t postExternal(int64_t port) {
  CObject external = {.type = 8};
  external.value.as_external_typed_data.type = 2;
  external.value.as_external_typed_data.length = 1;
  external.value.as_external_typed_data.data = malloc(1);
  external.value.as_external_typed_data.peer =
      external.value.as_external_typed_data.data;
  external.value.as_external_typed_data.callback = finalize;
  return post(port, &external);
}
''';

const portsDart = r'''
import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';
final lib = DynamicLibrary.open('LIBRARY');
final postText = lib.lookupFunction<Int8 Function(Int64, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>('postText');
final postMany = lib.lookupFunction<Int8 Function(Int64, Int64), int Function(int, int)>('postMany');
final postBad = lib.lookupFunction<Int Function(Int64), int Function(int)>('postBad');
final postInThread = lib.lookupFunction<Void Function(Int64), void Function(int)>('postInThread');
final postExternal = lib.lookupFunction<Int8 Function(Int64), int Function(int)>('postExternal');
@Native<Pointer<Uint8> Function(Size)>() external Pointer<Uint8> malloc(int n);
Pointer<Uint8> text(String s) { final p = malloc(s.length + 1); for (var i = 0; i < s.length; i++) { p[i] = s.codeUnitAt(i); } p[s.length] = 0; return p; }
void main() async {
  lib.lookupFunction<Void Function(Pointer<NativeFunction<Int8 Function(Int64, Pointer<Dart_CObject>)>>), void Function(Pointer<NativeFunction<Int8 Function(Int64, Pointer<Dart_CObject>)>>)>('setPost')(NativeApi.postCObject);
  print('${NativeApi.majorVersion}.${NativeApi.minorVersion} ${NativeApi.postCObject != nullptr}');
  final port = ReceivePort(), other = ReceivePort();
  final id = port.sendPort.nativePort;
  print(id == port.sendPort.nativePort);
  final messages = StreamIterator(port);
  print(postText(id, text('first')));
  await messages.moveNext(); print(messages.current);
  print(postMany(id, other.sendPort.nativePort));
  await messages.moveNext();
  final many = messages.current as List;
  print(many.length); print(many);
  print('${identical(many[0], many[1])} ${identical(many.last, many)} ${many[6].runtimeType} ${many[7].runtimeType}');
  print('${many[8] == other.sendPort} ${many[9] is Capability}');
  (many[8] as SendPort).send('through C'); print(await other.first);
  print(postBad(id));
  postInThread(id);
  var sum = 0;
  while (await messages.moveNext() && messages.current != 'done') { sum += messages.current as int; }
  print(sum);
  // Other isolates find what C knows ports as, and ports of theirs end with them.
  final send = port.sendPort;
  print(await Isolate.run(() => send.nativePort) == id);
  final theirs = await Isolate.run(() => RawReceivePort().sendPort.nativePort);
  print(postText(theirs, text('gone')));
  // What was closed stays closed.
  final shut = RawReceivePort(), kept = shut.sendPort;
  shut.close();
  print(postText(kept.nativePort, text('shut')));
  final closed = ReceivePort(), closedId = closed.sendPort.nativePort;
  print(postExternal(closedId)); closed.close();
  await Future.delayed(Duration(milliseconds: 50));
  print(postText(closedId, text('closed')));
  // Native ports.
  final makeEcho = lib.lookupFunction<Int64 Function(Pointer, Int64), int Function(Pointer, int)>('makeEcho');
  final echoId = makeEcho(NativeApi.newNativePort, id);
  print(lib.lookupFunction<Int8 Function(Int64, Int64), int Function(int, int)>('postPort')(id, echoId));
  await messages.moveNext();
  final echo = messages.current as SendPort;
  print(echo.nativePort == echoId);
  for (final m in [null, true, 5, 1 << 40, -1 << 33, 2.5, 'héllo 😀', [1, 'a', [2.5]], Uint8List.fromList([1, 2]), Int16List.fromList([3, -4]), Float64List(1), port.sendPort, ['x', 'x'], TransferableTypedData.fromList([Uint8List(2)])]) {
    echo.send(m);
    await messages.moveNext(); final back = messages.current;
    print(back is SendPort ? 'SendPort ${back == port.sendPort}' : '${back.runtimeType} $back');
  }
  try { echo.send(Object()); } catch (e) { print(e); }
  print(postText(echoId, text('to native')));
  await messages.moveNext(); print(messages.current);
  // External data that a native port posts on is given up once.
  print(postExternal(echoId));
  await messages.moveNext(); print((messages.current as List<int>).length);
  final close = NativeApi.closeNativePort.asFunction<int Function(int)>();
  print('${close(echoId)} ${close(echoId)} ${postText(echoId, text('closed'))}');
  echo.send('dropped');
  messages.cancel(); other.close();
  print(postText(id, text('after')));
}
''';
