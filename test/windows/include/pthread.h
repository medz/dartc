// The threads that the C programs of the tests start, for a compiler whose
// library has other ones.
#pragma once
#define WIN32_LEAN_AND_MEAN
#include <stdlib.h>
#include <windows.h>

typedef struct {
  HANDLE handle;
  DWORD id;
} pthread_t;

typedef struct {
  void *(*run)(void *);
  void *argument;
} pthread_start;

static DWORD WINAPI pthread_run(void *given) {
  pthread_start start = *(pthread_start *)given;
  free(given);
  start.run(start.argument);
  return 0;
}

static inline int pthread_create(pthread_t *thread, const void *attributes,
                                 void *(*run)(void *), void *argument) {
  pthread_start *start = malloc(sizeof *start);
  *start = (pthread_start){run, argument};
  thread->handle = CreateThread(NULL, 0, pthread_run, start, 0, &thread->id);
  return thread->handle == NULL;
}

static inline int pthread_join(pthread_t thread, void **result) {
  WaitForSingleObject(thread.handle, INFINITE);
  return !CloseHandle(thread.handle);
}

static inline pthread_t pthread_self(void) {
  return (pthread_t){NULL, GetCurrentThreadId()};
}

static inline int pthread_equal(pthread_t a, pthread_t b) {
  return a.id == b.id;
}
