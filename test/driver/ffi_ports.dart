/// Posting from C to ports of Dart.
const portsC = r'''
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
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

int postTextWidths(int64_t port) {
  int posted = postText(port, "");
  posted += postText(port, "a\xc3\xbf");
  posted += postText(port, "b\xc4\x80");
  return posted + postText(port, "\xed\xa0\x80" "c" "\xed\xb0\x80"
                                 "\xf0\x90\x80\x80\xf4\x8f\xbf\xbf");
}

// Which prefixes ending after the first, second, third or fourth byte can be posted.
int postPrefixes(int64_t port, uint8_t lead, uint8_t second) {
  uint8_t bytes[5] = {lead, second, 0x80, 0x80, 0};
  int accepted = 0;
  for (int length = 4; length > 0; length--) {
    accepted |= (postText(port, (const char*)bytes) != 0) << (length - 1);
    bytes[length - 1] = 0;
  }
  return accepted;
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
  // Longer than the official runtime takes, whose bytes would not fit.
  CObject huge = {.type = 7, .value.as_typed_data = {11, (intptr_t)1 << 61, (const uint8_t*)""}};
  CObject many = {.type = 6, .value.as_array = {(intptr_t)1 << 61, values}};
  return post(port, &bad) + post(port, &array) + post(port, &data) +
         post(port, &huge) + post(port, &many) + postInt(port + 1, 1);
}

static void* run(void* argument) {
  int64_t port = (int64_t)(intptr_t)argument;
  for (int i = 0; i < 100; i++) postInt(port, i);
  postText(port, "done");
  return NULL;
}

int postInThread(int64_t port) {
  pthread_t thread;
  int failed = pthread_create(&thread, NULL, run, (void*)(intptr_t)port);
  if (failed == 0) pthread_detach(thread);
  return failed;
}

// A native port that posts what it is given to another port.
static int64_t reply;
static int32_t lastType;
static int8_t lastPosted;
static void echo(int64_t port, CObject* message) {
  lastType = message->type;
  lastPosted = post(reply, message);
}
// What the native port was last given, and whether it could post it on.
int32_t echoed(void) { return lastType * 10 + lastPosted; }
typedef int64_t (*NewPort)(const char*, void (*)(int64_t, CObject*), int8_t);
int64_t makeEcho(NewPort make, int64_t to) {
  reply = to;
  return make("echo", echo, 0);
}

int8_t postPort(int64_t to, int64_t port) {
  CObject object = {.type = 9, .value.as_send_port = {port, 0}};
  return post(to, &object);
}

// External data that Dart sees as C changes it, until it is collected, or
// the end.
static uint8_t shared[4] = {1, 2, 3, 4};
static void report(void* data, void* peer) {
  printf("finalized %s\n", (char*)peer);
  fflush(stdout);
}
int8_t postShared(int64_t port, int32_t type) {
  CObject external = {.type = type};
  external.value.as_external_typed_data.type = 2;
  external.value.as_external_typed_data.length = 4;
  external.value.as_external_typed_data.data = shared;
  external.value.as_external_typed_data.peer =
      type == 8 ? "shared" : "unmodifiable";
  external.value.as_external_typed_data.callback = report;
  return post(port, &external);
}
void changeShared(void) { shared[0] = 9; }

// Posts external data that is freed once it is given up.
int8_t postOwned(int64_t port) {
  uint8_t* owned = malloc(1);
  CObject external = {.type = 8};
  external.value.as_external_typed_data.type = 2;
  external.value.as_external_typed_data.length = 1;
  external.value.as_external_typed_data.data = owned;
  external.value.as_external_typed_data.peer = owned;
  external.value.as_external_typed_data.callback = finalize;
  return post(port, &external);
}

// External data of other kinds, which Dart can send on.
static float floats[8] = {1, 2, 3, 4, 5, 6, 7, 8};
static uint8_t clamped[2] = {7, 255};
static void nothing(void* data, void* peer) {}
int8_t postKinds(int64_t port) {
  CObject a = {.type = 8}, b = {.type = 8};
  a.value.as_external_typed_data.type = 13;
  a.value.as_external_typed_data.length = 2;
  a.value.as_external_typed_data.data = (uint8_t*)floats;
  a.value.as_external_typed_data.callback = nothing;
  b.value.as_external_typed_data.type = 3;
  b.value.as_external_typed_data.length = 2;
  b.value.as_external_typed_data.data = clamped;
  b.value.as_external_typed_data.callback = nothing;
  CObject* values[] = {&a, &b};
  CObject array = {.type = 6, .value.as_array = {2, values}};
  return post(port, &array);
}

// How many of those that postExternal posts were given up.
static int givenUpCount;
static void giveUp(void* data, void* peer) {
  free(peer);
  givenUpCount++;
}
int givenUp(void) { return givenUpCount; }

// Posts what is not delivered, whose finalizer is called anyway.
int8_t postExternal(int64_t port) {
  CObject external = {.type = 8};
  external.value.as_external_typed_data.type = 2;
  external.value.as_external_typed_data.length = 1;
  external.value.as_external_typed_data.data = malloc(1);
  external.value.as_external_typed_data.peer =
      external.value.as_external_typed_data.data;
  external.value.as_external_typed_data.callback = giveUp;
  return post(port, &external);
}
''';

const portsDart = r'''
import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';
final lib = DynamicLibrary.open('LIBRARY');
final postText = lib.lookupFunction<Int8 Function(Int64, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>('postText');
final postTextWidths = lib.lookupFunction<Int Function(Int64), int Function(int)>('postTextWidths');
final postPrefixes = lib.lookupFunction<Int Function(Int64, Uint8, Uint8), int Function(int, int, int)>('postPrefixes');
final postMany = lib.lookupFunction<Int8 Function(Int64, Int64), int Function(int, int)>('postMany');
final postBad = lib.lookupFunction<Int Function(Int64), int Function(int)>('postBad');
final postInThread = lib.lookupFunction<Int Function(Int64), int Function(int)>('postInThread');
final postExternal = lib.lookupFunction<Int8 Function(Int64), int Function(int)>('postExternal');
final postOwned = lib.lookupFunction<Int8 Function(Int64), int Function(int)>('postOwned');
@Native<Pointer<Uint8> Function(Size)>() external Pointer<Uint8> malloc(int n);
final keep = <Object>[];
// A list of its own, whose members would change what they give.
class Mine extends ListBase<Object?> {
  static var runs = 0;
  final TransferableTypedData inner;
  Mine(this.inner);
  int get length { runs++; return 1; }
  set length(int n) {}
  Object? operator [](int i) { runs++; return inner; }
  void operator []=(int i, Object? v) {}
}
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
  final widths = postTextWidths(id);
  print(widths);
  for (var i = 0; i < widths; i++) {
    await messages.moveNext();
    print((messages.current as String).codeUnits);
  }
  print(postMany(id, other.sendPort.nativePort));
  await messages.moveNext();
  final many = messages.current as List;
  print(many.length); print(many);
  print('${identical(many[0], many[1])} ${identical(many.last, many)} ${many[6].runtimeType} ${many[7].runtimeType}');
  print('${many[8] == other.sendPort} ${many[9] is Capability}');
  (many[8] as SendPort).send('through C'); print(await other.first);
  print(postBad(id));
  final strings = ReceivePort();
  final stringPort = strings.sendPort.nativePort;
  for (final first in [0, 0x61, 0x80, 0xc0, 0xc1, 0xc2, 0xdf, 0xe0, 0xe1, 0xed, 0xef, 0xf0, 0xf1, 0xf4, 0xf5, 0xff]) {
    print([for (final second in [0, 0x7f, 0x80, 0x8f, 0x90, 0x9f, 0xa0, 0xbf, 0xc0, 0xff])
      postPrefixes(stringPort, first, second)].join(','));
  }
  strings.close();
  if (postInThread(id) != 0) throw StateError('no thread');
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
  // Nor do other isolates open it again.
  final shutThere = RawReceivePort(), keptThere = shutThere.sendPort;
  shutThere.close();
  print(postText(await Isolate.run(() => keptThere.nativePort), text('shut there')));
  final openThere = RawReceivePort((_) {}), openSend = openThere.sendPort;
  final openId = await Isolate.run(() => openSend.nativePort);
  print(postText(openId, text('open there')));
  openThere.close();
  print(postText(openId, text('closed there')));
  // An exit whose message cannot be sent changes nothing, and the isolate
  // goes on.
  print(await Isolate.run(() {
    final stays = RawReceivePort((_) {}), stayId = stays.sendPort.nativePort;
    var caught = false;
    try { Isolate.exit(stays.sendPort, RawReceivePort()); } on ArgumentError { caught = true; }
    final posted = postText(stayId, text('stays'));
    stays.close();
    return '$caught $posted';
  }));
  final closed = ReceivePort(), closedId = closed.sendPort.nativePort;
  print(postOwned(closedId)); closed.close();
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
  final echoed = lib.lookupFunction<Int32 Function(), int Function()>('echoed');
  // What has been given already, or comes with what cannot be given, is
  // refused and not consumed.
  final used = TransferableTypedData.fromList([Uint8List(1)])..materialize();
  try { echo.send(used); } catch (e) { print(e); }
  final fresh = TransferableTypedData.fromList([Uint8List(3)]);
  try { echo.send([fresh, Object()]); } catch (e) { print(e.runtimeType); }
  print(fresh.materialize().lengthInBytes);
  // Lists other than those of the core library are refused without being run.
  final inside = TransferableTypedData.fromList([Uint8List(7)]);
  try { echo.send([Mine(inside)]); } catch (e) { print(e.runtimeType); }
  print('${Mine.runs} ${inside.materialize().lengthInBytes}');
  final before = TransferableTypedData.fromList([Uint8List(4)]);
  try { echo.send([before, used]); } catch (e) { print(e.runtimeType); }
  print(before.materialize().lengthInBytes);
  final both = [TransferableTypedData.fromList([Uint8List(5)]), TransferableTypedData.fromList([Uint8List(6)])];
  echo.send(both);
  await messages.moveNext(); print(messages.current);
  for (final each in both) { try { each.materialize(); } catch (e) { print(e.runtimeType); } }
  // A native port is given text that is not UTF-16 as unsupported, which it
  // cannot post on.
  echo.send('a\u{d800}b');
  await Future.delayed(Duration(milliseconds: 50));
  print(echoed());
  print(postText(echoId, text('to native')));
  await messages.moveNext(); print(messages.current);
  // External data that a native port is given is given up once its handler
  // returns, also when it posts it on, which copies it.
  final given = lib.lookupFunction<Int Function(), int Function()>('givenUp');
  print(postExternal(echoId));
  await messages.moveNext(); print((messages.current as List<int>).length);
  // Its thread gives it up after the handler returns, and not again.
  for (var i = 0; i < 10000 && given() == 0; i++) { await Future.delayed(Duration(milliseconds: 1)); }
  await Future.delayed(Duration(milliseconds: 20));
  print(given());
  final postShared = lib.lookupFunction<Int8 Function(Int64, Int32), int Function(int, int)>('postShared');
  print(postShared(id, 8));
  await messages.moveNext();
  final shared = messages.current as Uint8List;
  lib.lookupFunction<Void Function(), void Function()>('changeShared')();
  print('${shared.runtimeType} $shared');
  print(postShared(id, 13));
  await messages.moveNext();
  final unmodifiable = messages.current as Uint8List;
  // official: the list can be changed, though the view that would stop that
  // is made and dropped, and the data is marked deeply immutable.
  try { unmodifiable[0] = 1; } catch (e) { print(e.runtimeType); }
  print('${unmodifiable is Uint8List} $unmodifiable');
  keep.addAll([shared, unmodifiable]);
  print(lib.lookupFunction<Int8 Function(Int64), int Function(int)>('postKinds')(id));
  await messages.moveNext();
  final kinds = messages.current as List;
  final sent = await Isolate.run(() => kinds);
  print('${sent.map((list) => list.runtimeType)} $sent');
  final close = NativeApi.closeNativePort.asFunction<int Function(int)>();
  print('${close(echoId)} ${close(echoId)} ${postText(echoId, text('closed'))}');
  echo.send('dropped');
  messages.cancel(); other.close();
  print(postText(id, text('after')));
}
''';
