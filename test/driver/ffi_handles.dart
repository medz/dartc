/// The handles of the Dart API, which C has for objects of Dart.
const handlesC = r'''
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef void* Handle;
typedef struct { const char* name; void* function; } Entry;
typedef struct { int major; int minor; const Entry* functions; } Api;
typedef struct { int64_t id; int64_t origin; } PortEx;
typedef void (*Finalizer)(void*, void*);

// What dart_api_dl.c looks up, as it does.
#define FUNCTIONS(F)                                                    \
  F(Dart_IsError, int8_t, (Handle))                                     \
  F(Dart_IsApiError, int8_t, (Handle))                                  \
  F(Dart_IsUnhandledExceptionError, int8_t, (Handle))                   \
  F(Dart_IsCompilationError, int8_t, (Handle))                          \
  F(Dart_IsFatalError, int8_t, (Handle))                                \
  F(Dart_GetError, const char*, (Handle))                               \
  F(Dart_ErrorHasException, int8_t, (Handle))                           \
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
  F(Dart_Post, int8_t, (int64_t, Handle))                               \
  F(Dart_NewSendPort, Handle, (int64_t))                                \
  F(Dart_NewSendPortEx, Handle, (PortEx))                               \
  F(Dart_SendPortGetId, Handle, (Handle, int64_t*))                     \
  F(Dart_SendPortGetIdEx, Handle, (Handle, PortEx*))                    \
  F(Dart_GetCurrentThreadOwnsIsolate, int8_t, (int64_t))                \
  F(Dart_EnterScope, void, (void))                                      \
  F(Dart_ExitScope, void, (void))                                       \
  F(Dart_IsNull, int8_t, (Handle))                                      \
  F(Dart_Null, Handle, (void))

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
  print(newSendPort(raw.sendPort.nativePort) == raw.sendPort);
  print(newSendPortEx(raw.sendPort.nativePort) == raw.sendPort);
  print('${idOf(raw.sendPort) == raw.sendPort.nativePort} ${idOf('no')}');
  raw.close();
  print(isolates());
  print('${mainPort() == Isolate.current.controlPort.nativePort} ${owns(mainPort())}');
  print(scoped(box));
  print(call(Pointer.fromFunction<Handle Function(Handle)>(twice), 7));
  try { call(Pointer.fromFunction<Handle Function(Handle)>(fail), 8); } catch (e) { print('caught $e'); }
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
