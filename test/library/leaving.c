#include "leaving.h"
#include <stdio.h>
#ifndef _WIN32
#include <unistd.h>

// The number that the next file gets, which is the lowest that is free.
static int next_file(void) {
  int file = dup(1);
  close(file);
  return file;
}
#else
static int next_file(void) { return 3; }
#endif

typedef int32_t (*visit_function)(int32_t);

// The isolate ends between frames of C, which go on.
static int32_t nested(int32_t n) {
  printf("nested %lld\n", (long long)leave(0));
  printf("again %lld\n", (long long)leave(5));
  return n;
}

static void show(struct Pair p) {
  printf("pair %lld %g\n", (long long)p.first, p.second);
}

int main(int argc, char **argv) {
  int first = next_file();
  hold();
  void (*tell)(int32_t) = (void (*)(int32_t))listener();
  visit_function visit = (visit_function)visitor();
  // Print statements of Dart write at once.
  setvbuf(stdout, NULL, _IONBF, 0);
  switch (argc - 1) {
  case 0:
  case 1:
  case 2:
    printf("leave %lld\n", (long long)leave(argc - 1));
    break;
  case 3:
    printf("outer %lld\n", (long long)outer((void *)nested, 3));
    break;
  case 4:
    printf("visit %d\n", visit(-1));
    break;
  case 5:
    printf("outer %lld\n", (long long)outer((void *)visit, -1));
    break;
  case 6:
    show(pair(-1));
    break;
  }
  if (argc < 8 && next_file() != first) printf("A file is still open\n");
  tell(1);
  printf("leave %lld\n", (long long)leave(9));
  printf("visit %d\n", visit(1));
  printf("outer %lld\n", (long long)outer((void *)visit, 2));
  show(pair(9));
  return 17;
}
