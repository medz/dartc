// Each function needs another way in which a linker binds C to C and to the
// system.
#define _GNU_SOURCE
#include "library.h"

#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <regex.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

extern void nobody_has_this(void) __attribute__((weak));

int counter = 5;
static char zeros[100000];
// More than a page, so that what the program itself has moves. All but the last
// stays zero.
static int64_t untouched[2100] = {[2099] = 7};
static int twice(int x) { return x * 2; }
static int square(int x) { return x * x; }
static int (*const operations[])(int) = {twice, square, from_other};
static int *middle = &shared_table[2];

int via_table(int operation, int x) { return operations[operation](x); }

int is_untouched(void) {
  for (int i = 0; i < 2099; i++) {
    if (((volatile int64_t *)untouched)[i]) return 0;
  }
  return ((volatile int64_t *)untouched)[2099] == 7;
}

int via_pointer(void) { return *middle + middle[1]; }

int fill(int x) {
  memset(zeros, x, sizeof zeros);
  return zeros[0] + zeros[sizeof zeros - 1] + counter++;
}

// Compilers make a table of distances of this.
const char *name_of(int x) {
  switch (x) {
  case 0: return "zero";
  case 1: return "one";
  case 2: return "two";
  case 3: return "three";
  case 4: return "four";
  case 5: return "five";
  case 6: return "six";
  default: return "many";
  }
}

// And one of places in the code of this.
int choose(int x, int y) {
  switch (x) {
  case 0: return from_other(y);
  case 1: return square(y) + counter;
  case 2: return (int)strlen(name_of(y));
  case 3: return y / 3;
  case 4: return abs(y);
  case 5: return via_pointer() - y;
  case 6: return getpid() > 0;
  default: return -1;
  }
}

// Without an instruction for it, compilers call a function that divides.
int64_t divide_wide(int64_t high, int64_t low, int64_t by) {
  return (int64_t)((((__int128)high << 64) | (uint64_t)low) / by);
}

int is_absent(void) { return nobody_has_this == 0; }

int keeps_errno(int wanted) {
  close(-1);
  int first = errno;
  errno = wanted;
  for (volatile int i = 0; i < 1000; i++) {
  }
  return first == EBADF && errno == wanted;
}

// glibc has an old function for each of these three, which fails.
int real_path(void) {
  char *path = realpath("/usr/.", 0);
  int same = path && !strcmp(path, "/usr");
  free(path);
  return same;
}

int match_from(void) {
  regex_t expression;
  regmatch_t match[1] = {{1, 4}};
  regcomp(&expression, "b", REG_EXTENDED);
  int failed = regexec(&expression, "bxbx", 1, match, REG_STARTEND);
  regfree(&expression);
  return failed ? -1 : (int)match[0].rm_so;
}

int wait_times_out(void) {
  pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
  pthread_cond_t condition;
  struct timeval now;
  pthread_cond_init(&condition, 0);
  gettimeofday(&now, 0);
  struct timespec until = {now.tv_sec, now.tv_usec * 1000};
  pthread_mutex_lock(&mutex);
  int result = pthread_cond_timedwait(&condition, &mutex, &until);
  pthread_mutex_unlock(&mutex);
  pthread_cond_destroy(&condition);
  return result == ETIMEDOUT;
}

void tell(const char *text) {
  fprintf(stderr, "%s\n", text);
  fprintf(stdout, "%s\n", text);
  fflush(stdout);
}

int sees_environment(void) {
  extern char **environ;
  setenv("DARTC_STATIC", "yes", 1);
  for (char **each = environ; *each; each++) {
    if (!strcmp(*each, "DARTC_STATIC=yes")) return 1;
  }
  return 0;
}

double power(double x, double y) { return pow(x, y); }

int call_back(int (*function)(int), int x) { return function(x) + 1; }
