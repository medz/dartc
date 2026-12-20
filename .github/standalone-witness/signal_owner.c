// The sole host thread admits SIGALRM and blocks SIGUSR2. A worker must
// neither share the host TLS via a C call nor run its signal handler.
#define _GNU_SOURCE
#include "roots.h"
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <sys/time.h>
#include <sys/syscall.h>
#include <unistd.h>

static volatile sig_atomic_t owner, handlers, wrong;
static void signal_owner(int sig) {
  int saved = errno;
  if (sig != SIGALRM || syscall(SYS_gettid) != owner) wrong = 1;
  ++handlers;
  errno = saved;
}

int main(void) {
  sigset_t desired, prior, after;
  owner = syscall(SYS_gettid);
  sigemptyset(&desired);
  sigaddset(&desired, SIGUSR2);
  if (sigprocmask(SIG_SETMASK, &desired, &prior)) return 1;
  struct sigaction action = {.sa_handler=signal_owner};
  sigemptyset(&action.sa_mask);
  if (sigaction(SIGALRM, &action, 0)) return 2;
  const struct itimerval timer = {{0, 250}, {0, 250}}, off = {{0,0}, {0,0}};
  if (setitimer(ITIMER_REAL, &timer, 0)) return 3;
  for (int i = 0; i != 4; ++i) {
    errno = EDOM;
    if (independent(8000000, 81) != 9 || errno != EDOM) return 4;
    if (alongside(8000000, 7812) != INT64_C(5850080104682465642) || errno != EDOM) return 5;
    if (sigprocmask(SIG_SETMASK, 0, &after)) return 6;
    for (int j = 1; j < NSIG; ++j)
      if (sigismember(&desired, j) != sigismember(&after, j)) return 7;
  }
  if (setitimer(ITIMER_REAL, &off, 0) || sigprocmask(SIG_SETMASK, &prior, 0)) return 8;
  printf("owner %d handlers %d wrong %d\n", owner, handlers, wrong);
  return !handlers || wrong;
}
