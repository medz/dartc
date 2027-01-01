// A host of the library of dartc. Its first argument says what it does with it,
// and the others are what dartc_run gets.
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <signal.h>

#include "dartc.h"

static pthread_t caller;

static void print(void *context, int32_t stream, const char *text,
                  int64_t length) {
  if (!pthread_equal(caller, pthread_self())) printf("[another thread]");
  printf("%s%d: %.*s", (const char *)context, stream, (int)length, text);
}

// Calls the library from inside of a call, which has to refuse it.
static void again(void *context, int32_t stream, const char *text,
                  int64_t length) {
  int32_t exit_code = -1;
  (void)stream, (void)text, (void)length;
  dartc_run(1, (const char *const[]){"--version"}, print, context, &exit_code);
  printf("inside %d\n", exit_code);
}

static void complain(void *context, int32_t stream, const char *text,
                     int64_t length) {
  (void)context;
  if (stream == 2) printf("%.*s", (int)length, text);
}

#ifdef CROWDED
// The linker leads whoever starts a thread to the first of these.
int __real_pthread_create(pthread_t *, const pthread_attr_t *,
                          void *(*)(void *), void *);
static int is_full;

int __wrap_pthread_create(pthread_t *thread, const pthread_attr_t *how,
                          void *(*start)(void *), void *argument) {
  if (is_full) return EAGAIN;
  return __real_pthread_create(thread, how, start, argument);
}
#endif

struct call {
  int count;
  char **arguments;
  int32_t exit_code;
};

static void *work(void *given) {
  struct call *call = given;
  dartc_run(call->count, (const char *const *)call->arguments, complain,
            NULL, &call->exit_code);
  return NULL;
}

int main(int argc, char **argv) {
  if (argc < 2) return 2;
  const char *what = argv[1];
  const int count = argc - 2;
  const char *const *arguments = (const char *const *)argv + 2;
  caller = pthread_self();
  int32_t exit_code = -1;
  if (!strcmp(what, "twice")) {
    for (int i = 0; i < 2; i++) {
      dartc_run(count, arguments, print, "", &exit_code);
      printf("exit %d\n", exit_code);
    }
  } else if (!strcmp(what, "nowhere")) {
    dartc_run(count, arguments, NULL, NULL, NULL);
    puts("returned");
  } else if (!strcmp(what, "inside")) {
    dartc_run(count, arguments, again, "in ", &exit_code);
    printf("exit %d\n", exit_code);
  } else if (!strcmp(what, "threads")) {
    // All of them the same, so that they meet in every file.
    pthread_t threads[4];
    struct call calls[4];
    for (int round = 0; round < 5; round++) {
      for (int i = 0; i < 4; i++) {
        calls[i] = (struct call){count, argv + 2, -1};
        if (pthread_create(&threads[i], NULL, work, &calls[i])) return 1;
      }
      for (int i = 0; i < 4; i++) {
        pthread_join(threads[i], NULL);
        if (calls[i].exit_code) printf("exit %d\n", calls[i].exit_code);
      }
    }
    puts("joined");
#ifdef CROWDED
  } else if (!strcmp(what, "crowded")) {
    is_full = 1;
    dartc_run(count, arguments, complain, "", &exit_code);
    printf("exit %d\n", exit_code);
    is_full = 0;
    dartc_run(count, arguments, print, "", &exit_code);
    printf("exit %d\n", exit_code);
#endif
#ifndef _WIN32
  } else if (!strcmp(what, "childless")) {
    signal(SIGCHLD, SIG_IGN);
    dartc_run(count, arguments, print, "", &exit_code);
    printf("exit %d\n", exit_code);
#endif
  } else {
    return 2;
  }
  return 0;
}
