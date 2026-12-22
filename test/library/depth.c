#define _GNU_SOURCE
#include "depth.h"
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static const int faults[] = {SIGSEGV, SIGBUS};

static void on_fault(int number, siginfo_t *info, void *context) {
  _exit(number == faults[0] || number == faults[1] ? 7 : 8);
}

/// Whether both signals still have the action of the host.
static int unchanged(void) {
  for (int i = 0; i < 2; i++) {
    struct sigaction now;
    sigaction(faults[i], NULL, &now);
    if (now.sa_sigaction != on_fault) return 0;
  }
  return 1;
}

static void *exhaust(void *unused) {
  static char memory[1 << 16];
  stack_t own = {.ss_sp = memory, .ss_size = sizeof memory};
  sigaltstack(&own, NULL);
  return (void *)(intptr_t)depth(1000000000);
}

/// How a process ends whose thread exhausts its stack in the library.
static int end(int threaded) {
  fflush(stdout);
  const pid_t child = fork();
  if (child == 0) {
    pthread_t thread;
    if (threaded && !pthread_create(&thread, NULL, exhaust, NULL)) {
      pthread_join(thread, NULL);
    } else {
      exhaust(NULL);
    }
    _exit(0);
  }
  int status;
  waitpid(child, &status, 0);
  return status;
}

int main(void) {
  // 1, then 1 + 1, then 1 + 2 * 3.
  printf("%d %d\n", (int)depth(1), (int)depth(3));
  for (int threaded = 0; threaded < 2; threaded++) {
    const int status = end(threaded);
    const int number = WIFSIGNALED(status) ? WTERMSIG(status) : 0;
    printf("%d ", number == SIGSEGV || number == SIGBUS);
  }

  struct sigaction own;
  memset(&own, 0, sizeof own);
  own.sa_sigaction = on_fault;
  own.sa_flags = SA_SIGINFO | SA_ONSTACK;
  sigaction(SIGSEGV, &own, NULL);
  sigaction(SIGBUS, &own, NULL);
  const int before = (int)depth(1000);
  printf("%d ", before != -1 && unchanged());
  for (int threaded = 0; threaded < 2; threaded++) {
    const int status = end(threaded);
    printf("%d ", WIFEXITED(status) && WEXITSTATUS(status) == 7);
  }
  printf("%d\n", unchanged());
  return 0;
}
