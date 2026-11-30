/// The handles of the Dart API, which C has for objects of Dart.
const handlesC = r'''
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

typedef void* Handle;
typedef struct { const char* name; void* function; } Entry;
typedef struct { int major; int minor; const Entry* functions; } Api;
typedef struct { int64_t id; int64_t origin; } PortEx;
typedef void (*Finalizer)(void*, void*);
typedef void (*Handler)(int64_t, void*);

// What dart_api_dl.c looks up, as it does, of the types of dart_api.h.
#define FUNCTIONS(F)                                                    \
  F(Dart_IsError, bool, (Handle))                                     \
  F(Dart_IsApiError, bool, (Handle))                                  \
  F(Dart_IsUnhandledExceptionError, bool, (Handle))                   \
  F(Dart_IsCompilationError, bool, (Handle))                          \
  F(Dart_IsFatalError, bool, (Handle))                                \
  F(Dart_GetError, const char*, (Handle))                               \
  F(Dart_ErrorHasException, bool, (Handle))                           \
  F(Dart_ErrorGetException, Handle, (Handle))                           \
  F(Dart_ErrorGetStackTrace, Handle, (Handle))                          \
  F(Dart_NewApiError, Handle, (const char*))                            \
  F(Dart_NewCompilationError, Handle, (const char*))                    \
  F(Dart_NewUnhandledExceptionError, Handle, (Handle))                  \
  F(Dart_PropagateError, void, (Handle))                                \
  F(Dart_HandleFromPersistent, Handle, (Handle))                        \
  F(Dart_HandleFromWeakPersistent, Handle, (Handle))                    \
  F(Dart_NewPersistentHandle, Handle, (Handle))                         \
  F(Dart_SetPersistentHandle, void, (Handle, Handle))                   \
  F(Dart_DeletePersistentHandle, void, (Handle))                        \
  F(Dart_NewWeakPersistentHandle, Handle, (Handle, void*, intptr_t, Finalizer)) \
  F(Dart_DeleteWeakPersistentHandle, void, (Handle))                    \
  F(Dart_NewFinalizableHandle, Handle, (Handle, void*, intptr_t, Finalizer)) \
  F(Dart_DeleteFinalizableHandle, void, (Handle, Handle))               \
  F(Dart_CurrentIsolate, void*, (void))                                 \
  F(Dart_ExitIsolate, void, (void))                                     \
  F(Dart_EnterIsolate, void, (void*))                                   \
  F(Dart_GetMainPortId, int64_t, (void))                                \
  F(Dart_Post, bool, (int64_t, Handle))                               \
  F(Dart_NewSendPort, Handle, (int64_t))                                \
  F(Dart_NewSendPortEx, Handle, (PortEx))                               \
  F(Dart_SendPortGetId, Handle, (Handle, int64_t*))                     \
  F(Dart_SendPortGetIdEx, Handle, (Handle, PortEx*))                    \
  F(Dart_GetCurrentThreadOwnsIsolate, bool, (int64_t))                \
  F(Dart_EnterScope, void, (void))                                      \
  F(Dart_ExitScope, void, (void))                                       \
  F(Dart_IsNull, bool, (Handle))                                      \
  F(Dart_Null, Handle, (void))                                          \
  F(Dart_PostInteger, bool, (int64_t, int64_t))                       \
  F(Dart_NewNativePort, int64_t, (const char*, Handler, int8_t))        \
  F(Dart_NewConcurrentNativePort, int64_t, (const char*, Handler, intptr_t)) \
  F(Dart_CloseNativePort, bool, (int64_t))

#define DECLARE(name, R, A) static R(*name) A;
FUNCTIONS(DECLARE)

static void* find(const Entry* entries, const char* name) {
  for (; entries->name != NULL; entries++) {
    if (strcmp(entries->name, name) == 0) return entries->function;
  }
  return NULL;
}

intptr_t init(Api* api) {
  setvbuf(stdout, NULL, _IONBF, 0);
  if (api->major != 2) return -1;
#define FIND(name, R, A) name = (R(*) A)find(api->functions, #name);
  FUNCTIONS(FIND)
  int missing = 0;
#define CHECK(name, R, A) missing += name == NULL;
  FUNCTIONS(CHECK)
  printf("version %d.%d, missing %d\n", api->major, api->minor, missing);
  return 0;
}

Handle same(Handle h) { return h; }
int8_t isNull(Handle h) { return Dart_IsNull(h); }
Handle null_(void) { return Dart_Null(); }

static Handle kept;
void keep(Handle h) { kept = Dart_NewPersistentHandle(h); }
Handle kept_(void) { return Dart_HandleFromPersistent(kept); }
// A persistent handle is also a handle.
Handle keptDirectly(void) { return kept; }
void setKept(Handle h) { Dart_SetPersistentHandle(kept, h); }
void dropKept(void) { Dart_DeletePersistentHandle(kept); }

static void finalize(void* data, void* peer) { printf("finalized %s\n", (char*)peer); }
static Handle weak;
int weakly(Handle h) {
  weak = Dart_NewWeakPersistentHandle(h, "weak", 10, finalize);
  return weak == NULL;
}
Handle weak_(void) { return Dart_HandleFromWeakPersistent(weak); }
void dropWeak(void) { Dart_DeleteWeakPersistentHandle(weak); }
int finalizable(Handle h) {
  Handle f = Dart_NewFinalizableHandle(h, "finalizable", 10, finalize);
  if (f != NULL) Dart_DeleteFinalizableHandle(f, h);
  return f == NULL;
}

void inspect(Handle h) {
  printf("error %d api %d unhandled %d compilation %d fatal %d exception %d\n",
         Dart_IsError(h), Dart_IsApiError(h), Dart_IsUnhandledExceptionError(h),
         Dart_IsCompilationError(h), Dart_IsFatalError(h),
         Dart_ErrorHasException(h));
  printf("[%s]\n", Dart_GetError(h));
}
Handle unhandled(Handle e) { return Dart_NewUnhandledExceptionError(e); }
Handle inspected(Handle e) {
  Handle u = Dart_NewUnhandledExceptionError(e);
  inspect(u);
  inspect(e);
  inspect(Dart_NewApiError("api"));
  inspect(Dart_NewCompilationError("compilation"));
  // An error without an exception is its message.
  Handle api = Dart_NewUnhandledExceptionError(Dart_NewApiError("as text"));
  printf("%d\n", Dart_IsError(Dart_ErrorGetException(api)));
  return Dart_ErrorGetException(u);
}
Handle traceOf(Handle e) {
  return Dart_ErrorGetStackTrace(Dart_NewUnhandledExceptionError(e));
}
void propagate(Handle e) {
  Dart_PropagateError(Dart_NewUnhandledExceptionError(e));
  printf("not reached\n");
}

int8_t post(int64_t port, Handle h) { return Dart_Post(port, h); }
Handle newSendPort(int64_t port) { return Dart_NewSendPort(port); }
Handle newSendPortEx(int64_t port) {
  PortEx ex = {port, 0};
  return Dart_NewSendPortEx(ex);
}
int64_t idOf(Handle h) {
  int64_t id = 0;
  Handle r = Dart_SendPortGetId(h, &id);
  if (Dart_IsError(r)) {
    printf("[%s]\n", Dart_GetError(r));
    return -1;
  }
  PortEx ex = {0, 0};
  r = Dart_SendPortGetIdEx(h, &ex);
  return Dart_IsError(r) || ex.id != id ? -2 : id;
}

int isolates(void) {
  void* i = Dart_CurrentIsolate();
  int r = i != NULL;
  Dart_ExitIsolate();
  r = r * 10 + (Dart_CurrentIsolate() == NULL);
  r = r * 10 + Dart_GetCurrentThreadOwnsIsolate(0);
  Dart_EnterIsolate(i);
  r = r * 10 + (Dart_CurrentIsolate() == i);
  return r;
}
int64_t mainPort(void) { return Dart_GetMainPortId(); }
int8_t owns(int64_t port) { return Dart_GetCurrentThreadOwnsIsolate(port); }

Handle scoped(Handle h) {
  for (int i = 0; i < 1000; i++) {
    Dart_EnterScope();
    Handle n = Dart_Null();
    Dart_GetError(Dart_NewApiError("in a scope"));
    if (!Dart_IsNull(n)) printf("not null\n");
    Dart_ExitScope();
  }
  return h;
}

Handle apiError(void) { return Dart_NewApiError("api broke"); }
void compilation(void) {
  Dart_PropagateError(Dart_NewCompilationError("compilation broke"));
}

Handle call(Handle (*f)(Handle), Handle h) {
  Handle r = f(h);
  printf("error from the callback %d\n", Dart_IsError(r));
  return r;
}

// Which objects get weak and finalizable handles, whose finalizers run at the
// end, the first made first.
void handlesFor(Handle h, const char* what) {
  Handle w = Dart_NewWeakPersistentHandle(h, (void*)what, 100, finalize);
  Handle f = Dart_NewFinalizableHandle(h, (void*)what, 0, finalize);
  printf("%s %d %d\n", what, w != NULL, f != NULL);
}
void nullHandles(void) { handlesFor(Dart_Null(), "null"); }
void sizes(Handle h) {
  printf("%d %d\n", Dart_NewWeakPersistentHandle(h, "", -1, finalize) == NULL,
         Dart_NewFinalizableHandle(h, "", 0, NULL) == NULL);
}

static void error(const char* what, Handle h) {
  printf("%s %d %d [%s]\n", what, Dart_IsError(h), Dart_IsApiError(h),
         Dart_GetError(h));
}
void misuse(Handle port) {
  error("text", Dart_NewApiError("retry\n"));
  error("texts", Dart_NewApiError("two\n\n"));
  error("port 0", Dart_NewSendPort(0));
  PortEx zero = {0, 5};
  error("port ex 0", Dart_NewSendPortEx(zero));
  error("null exception", Dart_NewUnhandledExceptionError(Dart_Null()));
  Handle api = Dart_NewApiError("api");
  printf("same %d\n", Dart_NewUnhandledExceptionError(
                          Dart_NewUnhandledExceptionError(api)) != api);
  error("exception of api", Dart_ErrorGetException(api));
  error("exception of null", Dart_ErrorGetException(Dart_Null()));
  error("trace of api", Dart_ErrorGetStackTrace(api));
  error("trace of null", Dart_ErrorGetStackTrace(Dart_Null()));
  error("id to null", Dart_SendPortGetId(port, NULL));
  error("id ex to null", Dart_SendPortGetIdEx(port, NULL));
  int64_t id;
  error("id of null", Dart_SendPortGetId(Dart_Null(), &id));
  error("id of error", Dart_SendPortGetId(api, &id));
  printf("post to 0 %d\n", Dart_Post(0, port));
}

static void ignore(int64_t port, void* message) {}

// What tells the group of isolates apart, which is not the same each time.
void origins(Handle port) {
  int64_t native = Dart_NewNativePort("n", ignore, 0);
  PortEx ex = {0, 0}, main = {0, 0}, unknown = {0, 0}, back = {0, 0};
  Dart_SendPortGetIdEx(port, &ex);
  Dart_SendPortGetIdEx(Dart_NewSendPort(Dart_GetMainPortId()), &main);
  Dart_SendPortGetIdEx(Dart_NewSendPort(99), &unknown);
  PortEx foreign = {ex.id, 1234};
  Dart_SendPortGetIdEx(Dart_NewSendPortEx(foreign), &back);
  PortEx nativeEx = {0, 0};
  Dart_SendPortGetIdEx(Dart_NewSendPort(native), &nativeEx);
  printf("%d %d %ld %ld %ld\n", ex.origin != 0, main.origin == ex.origin,
         (long)unknown.origin, (long)back.origin, (long)nativeEx.origin);
  Dart_CloseNativePort(native);
}

// Native ports whose handler is given a message while it has another, if
// they may.
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static int handled, overlapped;
static void slow(int64_t port, void* message) {
  pthread_mutex_lock(&lock);
  int first = ++handled == 1;
  pthread_cond_broadcast(&changed);
  struct timespec until;
  clock_gettime(CLOCK_REALTIME, &until);
  until.tv_sec += 1;
  // The first waits for the second for a while.
  while (first && handled < 2) {
    if (pthread_cond_timedwait(&changed, &lock, &until) != 0) break;
  }
  if (first && handled >= 2) overlapped = 1;
  pthread_mutex_unlock(&lock);
}
static int overlaps(int64_t port) {
  handled = overlapped = 0;
  Dart_PostInteger(port, 1);
  Dart_PostInteger(port, 2);
  for (;;) {
    pthread_mutex_lock(&lock);
    int done = handled >= 2;
    pthread_mutex_unlock(&lock);
    if (done) break;
    usleep(1000);
  }
  usleep(20000);
  Dart_CloseNativePort(port);
  return overlapped;
}
void concurrency(void) {
  int one = overlaps(Dart_NewNativePort("one", slow, 1));
  int two = overlaps(Dart_NewConcurrentNativePort("two", slow, 2));
  printf("%d %d %ld\n", one, two, (long)Dart_NewNativePort("none", NULL, 0));
}
Handle foreignPort(Handle port) {
  PortEx ex = {0, 0};
  Dart_SendPortGetIdEx(port, &ex);
  ex.origin = 1234;
  return Dart_NewSendPortEx(ex);
}

// Another thread enters the isolate, which this one leaves, and uses the
// API, also for what has to be collected.
static Handle shared;
static int64_t sharedPort;
static int postedThere;
static void* there(void* isolate) {
  Dart_EnterIsolate(isolate);
  Dart_EnterScope();
  Handle object = Dart_HandleFromPersistent(shared);
  for (int i = 0; i < 200; i++) postedThere += Dart_Post(sharedPort, object);
  int64_t id = 0;
  Dart_SendPortGetId(Dart_NewSendPort(sharedPort), &id);
  postedThere += id == sharedPort;
  Dart_ExitScope();
  Dart_ExitIsolate();
  return NULL;
}
int elsewhere(Handle object, int64_t port) {
  shared = Dart_NewPersistentHandle(object);
  sharedPort = port;
  void* isolate = Dart_CurrentIsolate();
  Dart_ExitIsolate();
  pthread_t thread;
  if (pthread_create(&thread, NULL, there, isolate) != 0) return -1;
  pthread_join(thread, NULL);
  Dart_EnterIsolate(isolate);
  Dart_DeletePersistentHandle(shared);
  return postedThere;
}

// A thread that has entered the isolate calls back into it.
typedef int64_t (*Back)(int64_t);
static Back back;
static int64_t backSum;
static void* callThere(void* isolate) {
  Dart_EnterIsolate(isolate);
  for (int i = 0; i < 100; i++) backSum += back(i);
  Dart_ExitIsolate();
  return NULL;
}
int64_t callElsewhere(Back function) {
  back = function;
  backSum = 0;
  void* isolate = Dart_CurrentIsolate();
  Dart_ExitIsolate();
  pthread_t thread;
  if (pthread_create(&thread, NULL, callThere, isolate) != 0) return -1;
  pthread_join(thread, NULL);
  Dart_EnterIsolate(isolate);
  return backSum;
}

// Calls without handles can use the API too.
void plain(void) {
  Handle e = Dart_NewApiError("plain");
  printf("plain %d [%s]\n", Dart_IsError(e), Dart_GetError(e));
}
void plainPropagate(void) {
  Dart_PropagateError(Dart_NewUnhandledExceptionError(Dart_Null()));
  printf("not reached\n");
}
int64_t plainPropagateInt(int64_t x) {
  Dart_PropagateError(Dart_NewUnhandledExceptionError(Dart_Null()));
  return x;
}

// A function that is called later, given a handle.
void callLater(void (*f)(Handle), Handle h) { f(h); }

// Finalizers, the first of which deletes a handle, which can make the
// collector run before the second is called.
static Handle toDrop;
static void finalizeNow(void* data, void* peer) {
  printf("finalized %s\n", (char*)peer);
  fflush(stdout);
}
static void dropping(void* data, void* peer) {
  Dart_DeletePersistentHandle(toDrop);
  finalizeNow(data, peer);
}
void dropLater(Handle keep, Handle first, Handle second) {
  toDrop = Dart_NewPersistentHandle(keep);
  Dart_NewFinalizableHandle(first, "dropping", 0, dropping);
  Dart_NewFinalizableHandle(second, "after dropping", 0, finalizeNow);
}
''';

const handlesDart = r'''
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';
final lib = DynamicLibrary.open('LIBRARY');
final init = lib.lookupFunction<IntPtr Function(Pointer<Void>), int Function(Pointer<Void>)>('init');
final same = lib.lookupFunction<Handle Function(Handle), Object Function(Object)>('same');
final isNull = lib.lookupFunction<Int8 Function(Handle), int Function(Object)>('isNull');
final null_ = lib.lookupFunction<Handle Function(), Object Function()>('null_');
final keep = lib.lookupFunction<Void Function(Handle), void Function(Object)>('keep');
final kept = lib.lookupFunction<Handle Function(), Object Function()>('kept_');
final keptDirectly = lib.lookupFunction<Handle Function(), Object Function()>('keptDirectly');
final setKept = lib.lookupFunction<Void Function(Handle), void Function(Object)>('setKept');
final dropKept = lib.lookupFunction<Void Function(), void Function()>('dropKept');
final weakly = lib.lookupFunction<Int Function(Handle), int Function(Object)>('weakly');
final weak = lib.lookupFunction<Handle Function(), Object Function()>('weak_');
final dropWeak = lib.lookupFunction<Void Function(), void Function()>('dropWeak');
final finalizable = lib.lookupFunction<Int Function(Handle), int Function(Object)>('finalizable');
final unhandled = lib.lookupFunction<Handle Function(Handle), Object Function(Object)>('unhandled');
final inspected = lib.lookupFunction<Handle Function(Handle), Object Function(Object)>('inspected');
final traceOf = lib.lookupFunction<Handle Function(Handle), Object Function(Object)>('traceOf');
final propagate = lib.lookupFunction<Void Function(Handle), void Function(Object)>('propagate');
final post = lib.lookupFunction<Int8 Function(Int64, Handle), int Function(int, Object)>('post');
final newSendPort = lib.lookupFunction<Handle Function(Int64), Object Function(int)>('newSendPort');
final newSendPortEx = lib.lookupFunction<Handle Function(Int64), Object Function(int)>('newSendPortEx');
final idOf = lib.lookupFunction<Int64 Function(Handle), int Function(Object)>('idOf');
final isolates = lib.lookupFunction<Int Function(), int Function()>('isolates');
final mainPort = lib.lookupFunction<Int64 Function(), int Function()>('mainPort');
final owns = lib.lookupFunction<Int8 Function(Int64), int Function(int)>('owns');
final scoped = lib.lookupFunction<Handle Function(Handle), Object Function(Object)>('scoped');
final call = lib.lookupFunction<Handle Function(Pointer<NativeFunction<Handle Function(Handle)>>, Handle), Object Function(Pointer<NativeFunction<Handle Function(Handle)>>, Object)>('call');
Object twice(Object o) => [o, o];
Object fail(Object o) => throw StateError('failed with $o');
class Box { final int v; Box(this.v); toString() => 'Box($v)'; }
final kinds = <(Object, String)>[(5, 'small'), ((1 << 62) - 1, 'largest small'), (1 << 62, 'large'), (-(1 << 62), 'least small'), (2.5, 'double'), ('text', 'string'), (true, 'bool'), (Box(0), 'box'), (Pointer<Void>.fromAddress(8), 'pointer'), ((1, 2), 'record'), ([0], 'list')];
final handlesFor = lib.lookupFunction<Void Function(Handle, Pointer<Uint8>), void Function(Object, Pointer<Uint8>)>('handlesFor');
final nullHandles = lib.lookupFunction<Void Function(), void Function()>('nullHandles');
final sizes = lib.lookupFunction<Void Function(Handle), void Function(Object)>('sizes');
final misuse = lib.lookupFunction<Void Function(Handle), void Function(Object)>('misuse');
final origins = lib.lookupFunction<Void Function(Handle), void Function(Object)>('origins');
final concurrency = lib.lookupFunction<Void Function(), void Function()>('concurrency');
final foreignPort = lib.lookupFunction<Handle Function(Handle), Object Function(Object)>('foreignPort');
final plain = lib.lookupFunction<Void Function(), void Function()>('plain');
final elsewhere = lib.lookupFunction<Int Function(Handle, Int64), int Function(Object, int)>('elsewhere');
final callElsewhere = lib.lookupFunction<Int64 Function(Pointer<NativeFunction<Int64 Function(Int64)>>), int Function(Pointer<NativeFunction<Int64 Function(Int64)>>)>('callElsewhere');
final seen = <List<int>>[];
int back(int i) { seen.add(List.filled(1000, i)); return seen.length * i; }
int deep(int n) => n == 0 ? 0 : 1 + deep(n - 1);
final plainPropagate = lib.lookupFunction<Void Function(), void Function()>('plainPropagate');
final plainPropagateInt = lib.lookupFunction<Int64 Function(Int64), int Function(int)>('plainPropagateInt');
final dropLater = lib.lookupFunction<Void Function(Handle, Handle, Handle), void Function(Object, Object, Object)>('dropLater');
final callLater = lib.lookupFunction<Void Function(Pointer<NativeFunction<Void Function(Handle)>>, Handle), void Function(Pointer<NativeFunction<Void Function(Handle)>>, Object)>('callLater');
@Native<Pointer<Uint8> Function(Size)>() external Pointer<Uint8> malloc(int n);
Pointer<Uint8> text(String s) { final p = malloc(s.length + 1); for (var i = 0; i < s.length; i++) { p[i] = s.codeUnitAt(i); } p[s.length] = 0; return p; }
void main() async {
  print(init(NativeApi.initializeApiDLData));
  print(NativeApi.initializeApiDLData == NativeApi.initializeApiDLData);
  final box = Box(1);
  print('${identical(same(box), box)} ${same(3)} ${same('text')}');
  print('${isNull(box)} ${isNull(null_())} ${null_()}');
  keep(box);
  print('${identical(kept(), box)} ${identical(keptDirectly(), box)}');
  setKept('other'); print(kept()); dropKept();
  print(weakly(box)); print(identical(weak(), box)); dropWeak();
  print('${weakly(5)} ${finalizable(box)} ${finalizable(5)}');
  try { print(unhandled(StateError('returned'))); } catch (e) { print('caught $e'); }
  try { print(inspected('x')); } catch (e) { print('caught $e'); }
  print(traceOf('y'));
  try { propagate(ArgumentError('propagated')); } catch (e) { print('caught $e'); }
  for (var i = 0; i < 3; i++) {
    try { propagate(i); } on int catch (e) { print('caught again $e'); }
  }
  final port = ReceivePort();
  print('${post(port.sendPort.nativePort, [1, 'two', [3.5]])} ${post(99, 1)}');
  print(await port.first);
  try { post(port.sendPort.nativePort, box); } catch (e) { print(e.runtimeType); }
  final bytes = ReceivePort();
  print(post(bytes.sendPort.nativePort, [TransferableTypedData.fromList([Uint8List.fromList([1, 2])])]));
  print(((await bytes.first) as List).single.materialize().asUint8List());
  final raw = RawReceivePort();
  // C can post to a port whose number it was given through the API.
  final given = ReceivePort();
  print(post(idOf(given.sendPort), 'given'));
  print(await given.first);
  print(newSendPort(raw.sendPort.nativePort) == raw.sendPort);
  print(newSendPortEx(raw.sendPort.nativePort) == raw.sendPort);
  print('${idOf(raw.sendPort) == raw.sendPort.nativePort} ${idOf('no')}');
  raw.close();
  print(isolates());
  print('${mainPort() == Isolate.current.controlPort.nativePort} ${owns(mainPort())}');
  print(scoped(box));
  print(call(Pointer.fromFunction<Handle Function(Handle)>(twice), 7));
  try { call(Pointer.fromFunction<Handle Function(Handle)>(fail), 8); } catch (e) { print('caught $e'); }
  // They stay until the end, when their finalizers run.
  for (final (object, what) in kinds) {
    handlesFor(object, text(what));
  }
  nullHandles();
  sizes(box);
  final open = RawReceivePort();
  misuse(open.sendPort);
  origins(open.sendPort);
  concurrency();
  final foreign = foreignPort(open.sendPort) as SendPort;
  print(foreign == open.sendPort);
  try { foreign.send(Box(2)); } catch (e) { print(e.runtimeType); }
  open.close();
  final there = ReceivePort();
  print(elsewhere(['from', 'there', 1.5], there.sendPort.nativePort));
  print(await there.take(200).length);
  there.close();
  print(callElsewhere(Pointer.fromFunction<Int64 Function(Int64)>(back, 0)));
  final local = NativeCallable<Int64 Function(Int64)>.isolateLocal(back, exceptionalReturn: 0);
  print('${callElsewhere(local.nativeFunction)} ${seen.length} ${deep(10000)}');
  local.close();
  plain();
  try { plainPropagate(); } catch (e) { print('caught $e'); }
  try { print(plainPropagateInt(3)); } catch (e) { print('caught $e'); }
  final later = NativeCallable<Void Function(Handle)>.listener((Object o) => print('later ${identical(o, box)} $o'));
  final list = [1];
  callLater(later.nativeFunction, box);
  callLater(later.nativeFunction, list);
  list.add(2);
  await Future.delayed(Duration(milliseconds: 50));
  later.close();
  // Each finalizer is called once the one before it has returned, also when
  // that one makes the collector run.
  dropLater(Box(0), Box(1), Box(2));
  var garbage = <Object>[];
  for (var i = 0; i < 200000; i++) { garbage.add(Box(i)); if (garbage.length > 1000) garbage = []; }
  print('dropped ${garbage.length}');
  print(await Isolate.run(() {
    init(NativeApi.initializeApiDLData);
    keep('in another isolate');
    final port = RawReceivePort();
    final id = idOf(port.sendPort);
    port.close();
    return '${kept()} ${isolates()} ${id == port.sendPort.nativePort}';
  }));
}
''';

/// Errors that end the program.
const fatalDart = r'''
import 'dart:ffi';
final lib = DynamicLibrary.open('LIBRARY');
final init = lib.lookupFunction<IntPtr Function(Pointer<Void>), int Function(Pointer<Void>)>('init');
final api = lib.lookupFunction<Handle Function(), Object Function()>('apiError');
final compilation = lib.lookupFunction<Void Function(), void Function()>('compilation');
void main() {
  init(NativeApi.initializeApiDLData);
  try { compilation(); } catch (e) { print('caught $e'); }
  print('not reached');
}
''';
