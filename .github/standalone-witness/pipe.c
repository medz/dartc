#define _GNU_SOURCE
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
int main(int argc,char **argv) {
  assert(argc>=2);
  assert(fcntl(1,F_SETPIPE_SZ,4096)>0);
  int flags=fcntl(1,F_GETFL);
  assert(flags>=0 && !fcntl(1,F_SETFL,flags|O_NONBLOCK));
  execv(argv[1],argv+1);
  return 126;
}
