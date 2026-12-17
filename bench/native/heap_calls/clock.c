#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int64_t now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

static int measure(char **argv) {
  int status;
  struct rusage use;
#ifdef HOT
  int fd[2];
  int64_t start = 0, elapsed = 0;
  if (pipe(fd)) return 1;
#else
  int64_t start = now();
#endif
  pid_t child = fork();
  if (child == -1) return 1;
  if (!child) {
#ifdef HOT
    close(fd[0]);
    if (dup2(fd[1], STDOUT_FILENO) < 0) _exit(1);
    close(fd[1]);
#endif
    execv(argv[0], argv);
    _exit(127);
  }
#ifdef HOT
  // Observe two flushed lines. Forward all output, including any later
  // lines, for the same exact comparison as the whole-process timer.
  close(fd[1]);
  char c;
  while (read(fd[0], &c, 1) == 1) {
    if (c == '\n') {
      if (!start) start = now();
      else if (!elapsed) elapsed = now() - start;
    }
    putchar(c);
  }
  close(fd[0]);
  fflush(stdout);
  if (!elapsed) return 1;
#endif
  if (wait4(child, &status, 0, &use) != child) return 1;
#ifndef HOT
  int64_t elapsed = now() - start;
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
