// The functions of dart_api_dl.h, found by name in what the program gives.
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct handle *Handle;
struct entry { const char *name; void (*function)(void); };
struct api { int major, minor; const struct entry *functions; };
static const struct api *api;

static void *find(const char *name) {
  for (const struct entry *e = api->functions; e->name; e++) {
    if (!strcmp(e->name, name)) return (void *)e->function;
  }
  abort();
}

#define API(R, name, ...) ((R(*)(__VA_ARGS__))find("Dart_" #name))

int start(const struct api *data) {
  api = data;
  int count = 0;
  while (api->functions[count].name) count++;
  return api->major * 1000 + count;
}

bool is_error(Handle h) { return API(bool, IsError, Handle)(h); }

/// Gives what it gets, through a scope of its own.
Handle same(Handle object) {
  API(void, EnterScope, void)();
  Handle kept = API(Handle, NewPersistentHandle, Handle)(object);
  API(void, ExitScope, void)();
  Handle result = API(Handle, HandleFromPersistent, Handle)(kept);
  API(void, DeletePersistentHandle, Handle)(kept);
  return result;
}

Handle null_handle(void) { return API(Handle, Null, void)(); }
bool is_null(Handle h) { return API(bool, IsNull, Handle)(h); }

/// The kinds of errors, one bit for each answer that is right.
int errors(Handle object) {
  Handle a = API(Handle, NewApiError, const char *)("api");
  Handle c = API(Handle, NewCompilationError, const char *)("compile");
  Handle e = API(Handle, NewUnhandledExceptionError, Handle)(object);
  Handle t = API(Handle, NewUnhandledExceptionError, Handle)(a);
  const char *(*text)(Handle) = find("Dart_GetError");
  Handle (*thrown)(Handle) = find("Dart_ErrorGetException");
  return (is_error(a) && is_error(c) && is_error(e) && !is_error(object)) |
         (API(bool, IsApiError, Handle)(a) &&
          !API(bool, IsApiError, Handle)(c)) << 1 |
         API(bool, IsCompilationError, Handle)(c) << 2 |
         (API(bool, IsUnhandledExceptionError, Handle)(e) &&
          API(bool, ErrorHasException, Handle)(e)) << 3 |
         (!strcmp(text(a), "api") && !strcmp(text(t), "api") &&
          !strcmp(text(object), "")) << 4 |
         (!is_error(thrown(e)) && is_error(thrown(a))) << 5 |
         !is_error(API(Handle, ErrorGetStackTrace, Handle)(e)) << 6 |
         !API(bool, IsFatalError, Handle)(a) << 7;
}

Handle give_error(Handle object) {
  return API(Handle, NewUnhandledExceptionError, Handle)(object);
}

/// Never returns from [depth] functions of C.
double propagate(int depth, double x, Handle object) {
  double y = depth ? propagate(depth - 1, x * 1.5, object) : 0;
  if (!depth) API(void, PropagateError, Handle)(give_error(object));
  return y + x;
}

/// Calls the program, which can throw, and tells what it gave.
Handle call_back(Handle (*function)(Handle), Handle object) {
  Handle result = function(object);
  if (!is_error(result)) return result;
  return API(Handle, ErrorGetException, Handle)(result);
}

/// Calls a function of the program that calls propagate. The registers that C
/// keeps must have what they had.
double around(int (*function)(void), double a, double b, long c, long d) {
  int result = function();
  return a * 1000 + b * 100 + (double)(c * 10 + d) + result;
}

static Handle weak, finalizable, persistent;
static int finalized;

static void finalize(void *data, void *peer) {
  finalized += *(int *)peer;
  // The one function that is allowed here.
  if (persistent) API(void, DeletePersistentHandle, Handle)(persistent);
  persistent = NULL;
}

void hold(Handle object, Handle other) {
  static int one = 1, ten = 10, never = 100;
  weak = API(Handle, NewWeakPersistentHandle, Handle, void *, intptr_t,
             void *)(object, &one, 8, finalize);
  finalizable = API(Handle, NewFinalizableHandle, Handle, void *, intptr_t,
                    void *)(object, &ten, 8, finalize);
  Handle dropped = API(Handle, NewFinalizableHandle, Handle, void *, intptr_t,
                       void *)(object, &never, 8, finalize);
  API(void, DeleteFinalizableHandle, Handle, Handle)(dropped, object);
  persistent = API(Handle, NewPersistentHandle, Handle)(other);
}

bool holds(void) {
  Handle h = API(Handle, HandleFromWeakPersistent, Handle)(weak);
  return !API(bool, IsNull, Handle)(h);
}

int finalizations(void) { return finalized; }

bool post(int64_t port, Handle object) {
  return API(bool, Post, int64_t, Handle)(port, object);
}

struct port_ex { int64_t id, origin; };

/// Reads the port of [object] in both ways and makes another one of it.
Handle port_again(Handle object, Handle no_port) {
  int64_t id;
  struct port_ex both;
  if (is_error(API(Handle, SendPortGetId, Handle, int64_t *)(object, &id)) ||
      is_error(API(Handle, SendPortGetIdEx, Handle, struct port_ex *)(object, &both)) ||
      both.id != id || !is_error(API(Handle, SendPortGetId, Handle, int64_t *)(no_port, &id)) ||
      !API(bool, GetCurrentThreadOwnsIsolate, int64_t)(id) ||
      !API(int64_t, GetMainPortId, void)()) {
    abort();
  }
  return API(Handle, NewSendPortEx, struct port_ex)(both);
}

static void *post_number(void *port) {
  if (API(void *, CurrentIsolate, void)()) abort();
  if (API(bool, GetCurrentThreadOwnsIsolate, int64_t)(*(int64_t *)port)) abort();
  API(bool, PostInteger, int64_t, int64_t)(*(int64_t *)port, -7);
  return NULL;
}

void post_elsewhere(int64_t port) {
  pthread_t thread;
  pthread_create(&thread, NULL, post_number, &port);
  pthread_join(thread, NULL);
}

struct visit { void *isolate; int (*function)(void); int result; };

static void *visit(void *data) {
  struct visit *to = data;
  API(void, EnterIsolate, void *)(to->isolate);
  to->result = to->function();
  API(void, ExitIsolate, void)();
  return NULL;
}

/// Leaves the isolate to another thread, which calls the program.
int lend(int (*function)(void)) {
  struct visit to = {API(void *, CurrentIsolate, void)(), function, 0};
  API(void, ExitIsolate, void)();
  if (API(void *, CurrentIsolate, void)()) abort();
  pthread_t thread;
  pthread_create(&thread, NULL, visit, &to);
  pthread_join(thread, NULL);
  API(void, EnterIsolate, void *)(to.isolate);
  return to.result;
}

// Too long for a message to hold it itself.
enum { TEXT = 1 << 15 };

/// What the test needs of a `Dart_CObject`.
struct object {
  int32_t type;
  union {
    int32_t small;
    const char *text;
    int64_t words[5];
  } value;
};

static atomic_int running, peak, handled, wrong, limit;

/// Leaves only once as many run at once as may.
static void handle(int64_t port, struct object *message) {
  int now = atomic_fetch_add(&running, 1) + 1, seen = atomic_load(&peak);
  while (seen < now && !atomic_compare_exchange_weak(&peak, &seen, now)) {}
  while (atomic_load(&peak) < atomic_load(&limit)) sched_yield();
  int number = atomic_load(&handled);
  // One at a time also means in order.
  if (message->type == 2) {
    wrong += atomic_load(&limit) == 1 && message->value.small != number;
  } else {
    wrong += message->type != 5 || strlen(message->value.text) != TEXT - 1;
  }
  atomic_fetch_sub(&running, 1);
  atomic_fetch_add(&handled, 1);
}

/// How many handlers of a port for [size] have run at once, which is closed
/// while its messages wait. Less than zero if something else is wrong.
int concurrent(int size) {
  static char text[TEXT];
  memset(text, 'x', TEXT - 1);
  peak = handled = wrong = 0;
  limit = size;
  int64_t port = API(int64_t, NewConcurrentNativePort, const char *,
                     void (*)(int64_t, struct object *), intptr_t)("many", handle, size);
  if (!port) return -1;
  struct object large = {5, {.text = text}};
  for (int i = 0; i < 40; i++) {
    if (!API(bool, PostInteger, int64_t, int64_t)(port, i)) return -2;
  }
  if (!API(bool, PostCObject, int64_t, struct object *)(port, &large)) return -3;
  if (!API(bool, CloseNativePort, int64_t)(port)) return -4;
  if (API(bool, PostInteger, int64_t, int64_t)(port, 0)) return -5;
  while (atomic_load(&handled) < 41) sched_yield();
  return wrong ? -6 : peak;
}
