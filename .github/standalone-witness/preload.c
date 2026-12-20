#include <unistd.h>
#include <stdlib.h>
static void leave(void) { if(write(2,"exit\n",5)!=5)_exit(65); }
__attribute__((constructor)) static void start(void) {
  if(write(2,"preload\n",8)!=8 || atexit(leave))_exit(66);
}
__attribute__((destructor)) static void finish(void) {
  if(write(2,"fini\n",5)!=5)_exit(67);
}
long sample(long a) {return 2*a;}
