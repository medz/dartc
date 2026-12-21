#define _GNU_SOURCE
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int64_t nanos(struct timespec t) {
  return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

#if !defined(HOT) || defined(__linux__)
static int64_t now(void) {
  struct timespec t;
  if (clock_gettime(CLOCK_MONOTONIC, &t)) exit(1);
  return nanos(t);
}
#endif

#if defined(HOT) && defined(__linux__)
#include "linux_hot.h"
#endif

static int measure(char **argv) {
  int status;
  struct rusage use;
#if defined(HOT) && defined(__APPLE__)
  int fd[2];
  if (pipe(fd)) return 1;
#elif !defined(HOT)
  int64_t start = now();
#endif
  pid_t child = fork();
  if (child == -1) return 1;
  if (!child) {
#if defined(HOT) && defined(__APPLE__)
    close(fd[0]);
    // Descriptor 3 carries only the two stamps. Stdout goes directly
    // to the answer checker, just as in the whole-process measurement.
    if (dup2(fd[1], 3) < 0) _exit(1);
    if (fd[1] != 3) close(fd[1]);
    if (setenv("DYLD_INSERT_LIBRARIES", HOT_PROBE, 1)) _exit(1);
#elif defined(HOT)
    trace_writes();
#endif
    execv(argv[0], argv);
    _exit(127);
  }
#if defined(HOT) && defined(__linux__)
  int64_t elapsed = time_writes(child, &status, &use);
  if (elapsed <= 0) return 1;
#else
  if (wait4(child, &status, 0, &use) != child) return 1;
#ifdef HOT
  close(fd[1]);
  struct timespec stamps[2];
  if (read(fd[0], stamps, sizeof stamps) != sizeof stamps) return 1;
  close(fd[0]);
  int64_t elapsed = nanos(stamps[1]) - nanos(stamps[0]);
  if (elapsed <= 0) return 1;
#else
  int64_t elapsed = now() - start;
#endif
#endif
  if (!WIFEXITED(status)) return 1;
  long bytes = use.ru_maxrss;
#ifdef __linux__
  bytes *= 1024;
#endif
  fprintf(stderr, "\ndartc-time %lld %ld %lld %lld %ld\n",
      (long long)elapsed, bytes,
      use.ru_utime.tv_sec * 1000000LL + use.ru_utime.tv_usec,
      use.ru_stime.tv_sec * 1000000LL + use.ru_stime.tv_usec, use.ru_minflt);
  return WEXITSTATUS(status);
}

int main(int argc, char **argv) {
  if (argc < 2) return 64;
  if (strcmp(argv[1], "--batch")) return measure(argv + 1);
  int end = 2;
  while (end < argc && strcmp(argv[end], "--")) ++end;
  if (end == 2 || end == argc) return 64;
  for (int i = 2; i < end; ++i) {
    argv[end] = argv[i];
    int status = measure(argv + end);
    if (status) return status;
    if (write(STDOUT_FILENO, "", 1) != 1) return 1;
  }
  return 0;
}
