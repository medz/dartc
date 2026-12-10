#include <dart_native_api.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>

typedef bool (*Post)(Dart_Port, Dart_CObject *);
static Post post;
static Dart_Port port;
static uint8_t byte;
static atomic_int releases;

static void released(void *isolate, void *peer) {
  (void)isolate;
  if (peer == &byte) atomic_fetch_add(&releases, 1);
}

static void *send_one(void *result) {
  Dart_CObject message = {.type = Dart_CObject_kExternalTypedData};
  message.value.as_external_typed_data.type = Dart_TypedData_kUint8;
  message.value.as_external_typed_data.length = 1;
  message.value.as_external_typed_data.data = &byte;
  message.value.as_external_typed_data.peer = &byte;
  message.value.as_external_typed_data.callback = released;
  *(int *)result = post(port, &message);
  return NULL;
}

static int joined_send(void) {
  pthread_t thread;
  int accepted = -1;
  if (pthread_create(&thread, NULL, send_one, &accepted) != 0) abort();
  if (pthread_join(thread, NULL) != 0) abort();
  return accepted;
}

int post_before_exit(Dart_Port destination, Post function) {
  port = destination;
  post = function;
  return joined_send();
}

int post_after_exit(void) { return joined_send(); }
int release_count(void) { return atomic_load(&releases); }
