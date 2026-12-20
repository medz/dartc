#include <stdio.h>
#ifdef MARK
#include "hot.h"
#endif

// loader.c is compiled once with -Dmain=load_three. The library path
// follows the arm, including when the runner copies the caller for A/A.
int load_three(int argc, char **argv);

int main(int argc, char **argv) {
  char *args[] = {argv[0], IMAGE, NULL};
#ifdef MARK
  // Keep the first printf buffered until the third close has returned.
  static char buffer[4096];
  if (setvbuf(stdout, buffer, _IOFBF, sizeof buffer)) return 1;
  write_integer(1);
#endif
  int code = load_three(2, args);
#ifdef MARK
  if (fflush(stdout)) return 1;
  write_integer(code);
#endif
  return code;
}
