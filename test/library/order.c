// Hold a real allocating export at its first mmap. An integer export in
// another thread must still wait for it, even if the result is ready.
// Trace only the child created by this test. No timing assumptions.
#define _GNU_SOURCE
#include "steps.h"
#include <linux/futex.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ptrace.h>
#include <linux/ptrace.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

static int channel[2];
static int64_t answer;
static const char *name;

static void fail(const char *what) {
  perror(what);
  _exit(125);
}

static void *work(void *unused) {
  (void)unused;
  char ready;
  if (read(channel[0], &ready, 1) != 1 || ready != 'A') fail("read");
  if (raise(SIGUSR2)) fail("worker enter");
  if (!strcmp(name, "direct")) answer = direct_sum(2, 3);
  else if (!strcmp(name, "record")) answer = record_sum(2, 3);
  else if (!strcmp(name, "step")) answer = step(-6, 5);
  else if (!strcmp(name, "called")) answer = call_step(-6, 5);
  else if (!strcmp(name, "narrow")) answer = narrow_step(2, 3);
  else if (!strcmp(name, "unlocked")) answer = 5;
  else fail("mode");
  if (raise(SIGUSR2)) fail("worker exit");
  return NULL;
}

static void child(void) {
  if (ptrace(PTRACE_TRACEME, 0, 0, 0) || raise(SIGSTOP)) fail("trace");
  pthread_t peer;
  if (pthread_create(&peer, NULL, work, NULL)) fail("start");
  if (raise(SIGUSR1)) fail("enter");
  int64_t sum = list_sum(101);
  if (raise(SIGUSR1)) fail("leave");
  if (pthread_join(peer, NULL)) fail("join");
  if (sum != 5151 || answer != 5) fail("results");
  _exit(0);
}

static void resume(pid_t pid, int sig) {
  if (ptrace(PTRACE_SYSCALL, pid, 0, sig)) fail("continue");
}

int main(int argc, char **argv) {
  if (argc != 2) return 64;
  name = argv[1];
  if (pipe(channel)) fail("pipe");
  pid_t owner = fork();
  if (owner < 0) fail("fork");
  if (!owner) child();
  int status;
  if (waitpid(owner, &status, 0) != owner || !WIFSTOPPED(status)) fail("stop");
  const long flags = PTRACE_O_TRACECLONE | PTRACE_O_TRACESYSGOOD |
                     PTRACE_O_EXITKILL;
  if (ptrace(PTRACE_SETOPTIONS, owner, 0, flags)) fail("options");
  int entered = 0, stopped = 0, called = 0, waiting = 0, wake = 0;
  unsigned long long gate = 0;
  resume(owner, 0);
  for (;;) {
    pid_t pid = waitpid(-1, &status, __WALL);
    if (pid < 0) fail("wait");
    if (WIFEXITED(status)) {
      if (WEXITSTATUS(status)) fail("child");
      if (pid == owner) break;
      continue;
    }
    if (!WIFSTOPPED(status)) fail("signal");
    int sig = WSTOPSIG(status);
    if ((status >> 16) == PTRACE_EVENT_CLONE || sig == SIGSTOP) sig = 0;
    if (pid == owner && sig == SIGUSR1) {
      if (++entered == 2 && !stopped) fail("no allocation observed");
      sig = 0;
    }
    if (pid != owner && sig == SIGUSR2) {
      // The negative control returns without waiting. Let both threads
      // exit so the observer can report that failure and reap the child.
      if (++called == 2 && !waiting) resume(owner, 0);
      sig = 0;
    }
    if (sig == (SIGTRAP | 0x80)) {
      struct ptrace_syscall_info call;
      if (ptrace(PTRACE_GET_SYSCALL_INFO, pid, sizeof call, &call) < 0)
        fail("syscall");
      if (call.op == PTRACE_SYSCALL_INFO_ENTRY) {
        if (pid == owner && entered == 1 && call.entry.nr == SYS_mmap &&
            !stopped) {
          stopped = 1;
          if (write(channel[1], "A", 1) != 1) fail("release");
          continue;
        }
        if (call.entry.nr == SYS_futex) {
          unsigned long long address = call.entry.args[0];
          unsigned op = call.entry.args[1];
          if (pid != owner && called == 1 && !waiting &&
              op == FUTEX_WAIT_PRIVATE) {
            gate = address;
            if (!stopped || !gate || !call.entry.args[2]) fail("wait");
            fprintf(stderr, "%s waits at %#llx\n", name, gate);
            waiting = 1;
            resume(owner, 0);
          }
          if (pid == owner && waiting && address == gate &&
              op == FUTEX_WAKE_PRIVATE)
            ++wake;
        }
      }
      sig = 0;
    }
    resume(pid, sig);
  }
  if (entered != 2 || called != 2 || !stopped) fail("incomplete");
  if (!waiting) {
    fprintf(stderr, "%s returned with owner suspended\n", name);
    return 86;
  }
  if (!wake) fail("missing wake");
  printf("%s 5151 5\n", name);
  return 0;
}
