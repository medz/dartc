#define _GNU_SOURCE
#include "depth.h"
#include <pthread.h>
#include <stdio.h>
#ifdef _WIN32
#include <stdlib.h>
#include <windows.h>

static LONG WINAPI on_fault(EXCEPTION_POINTERS *info) {
  ExitProcess(
      info->ExceptionRecord->ExceptionCode == EXCEPTION_STACK_OVERFLOW ? 7 : 8);
}

static int handled;

static void handle(void) {
  handled = 1;
  SetUnhandledExceptionFilter(on_fault);
}

/// Whether an exception still goes to the host.
static int unchanged(void) {
  return SetUnhandledExceptionFilter(on_fault) == on_fault;
}

static void *exhaust(void *unused) {
  // What finds the host's handler needs more than that itself.
  ULONG kept = 1 << 16;
  SetThreadStackGuarantee(&kept);
  return (void *)(intptr_t)depth(1000000000);
}

/// How a process ends whose thread exhausts its stack in the library: 1 by the
/// host's own handler, 0 by the system.
static int end(int threaded) {
  char path[MAX_PATH], line[MAX_PATH + 8];
  GetModuleFileNameA(NULL, path, sizeof path);
  snprintf(line, sizeof line, "\"%s\" %d %d", path, threaded, handled);
  STARTUPINFOA start = {.cb = sizeof start};
  PROCESS_INFORMATION child;
  if (!CreateProcessA(path, line, NULL, NULL, 0, 0, NULL, NULL, &start, &child))
    return -1;
  WaitForSingleObject(child.hProcess, INFINITE);
  DWORD code;
  GetExitCodeProcess(child.hProcess, &code);
  fprintf(stderr, "ended with %lx\n", code);
  return code == 7 ? 1 : code == EXCEPTION_STACK_OVERFLOW ? 0 : -1;
}

/// What such a process does.
static void begin(int count, char **arguments) {
  if (count == 1) return;
  SetErrorMode(SEM_NOGPFAULTERRORBOX);
  if (atoi(arguments[2])) handle();
  pthread_t thread;
  if (atoi(arguments[1])) {
    pthread_create(&thread, NULL, exhaust, NULL);
    pthread_join(thread, NULL);
  } else {
    exhaust(NULL);
  }
  exit(0);
}
#else
#include <signal.h>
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

/// How a process ends whose thread exhausts its stack in the library: 1 by the
/// host's own handler, 0 by the system.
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
  if (WIFEXITED(status) && WEXITSTATUS(status) == 7) return 1;
  const int number = WIFSIGNALED(status) ? WTERMSIG(status) : 0;
  return number == SIGSEGV || number == SIGBUS ? 0 : -1;
}

static void handle(void) {
  struct sigaction own;
  memset(&own, 0, sizeof own);
  own.sa_sigaction = on_fault;
  own.sa_flags = SA_SIGINFO | SA_ONSTACK;
  sigaction(SIGSEGV, &own, NULL);
  sigaction(SIGBUS, &own, NULL);
}
#endif

int main(int count, char **arguments) {
#ifdef _WIN32
  begin(count, arguments);
#endif
  // 1, then 1 + 1, then 1 + 2 * 3.
  printf("%d %d\n", (int)depth(1), (int)depth(3));
  for (int threaded = 0; threaded < 2; threaded++) {
    printf("%d ", end(threaded) == 0);
  }

  handle();
  const int before = (int)depth(1000);
  printf("%d ", before != -1 && unchanged());
  for (int threaded = 0; threaded < 2; threaded++) {
    printf("%d ", end(threaded) == 1);
  }
  printf("%d\n", unchanged());
  return 0;
}
