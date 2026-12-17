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
  int64_t start = now();
  pid_t child = fork();
  if (child == -1) return 1;
  if (!child) {
    execv(argv[0], argv);
    _exit(127);
  }
  if (wait4(child, &status, 0, &use) != child) return 1;
  int64_t elapsed = now() - start;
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
