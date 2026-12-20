#include <unistd.h>
#include <stdlib.h>
static void leave(void) { write(2, "exit\n", 5); }
__attribute__((constructor)) static void start(void) {
  write(2, "preload\n", 8); atexit(leave);
}
__attribute__((destructor)) static void finish(void) {
  write(2, "fini\n", 5);
}
long sample(long a) {return 2*a;}
