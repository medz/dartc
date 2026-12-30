#include "leaving.h"
#include <stdio.h>
#ifndef _WIN32
#include <fcntl.h>

// How many files are open, of which there are never many.
static int open_files(void) {
  int count = 0;
  for (int file = 0; file < 256; file++) {
    count += fcntl(file, F_GETFD) != -1;
  }
  return count;
}
#else
static int open_files(void) { return 0; }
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
  int open = open_files();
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
  if (argc < 8 && open_files() != open) printf("A file is still open\n");
  tell(1);
  printf("leave %lld\n", (long long)leave(9));
  printf("visit %d\n", visit(1));
  printf("outer %lld\n", (long long)outer((void *)visit, 2));
  show(pair(9));
  return 17;
}
