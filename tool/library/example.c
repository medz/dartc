/* Compiles the program that the first argument names to the second.
 *
 *   Linux:    cc example.c -I. -L. -ldartc -Wl,-rpath,'$ORIGIN' -o example
 *   macOS:    cc example.c -I. -L. -ldartc -Wl,-rpath,@loader_path -o example
 *   Windows:  cl example.c dartc.lib
 *   Or with the static library:
 *             cc example.c -I. libdartc.a -pthread -o example
 *             cl example.c dartc-static.lib ws2_32.lib iphlpapi.lib dnsapi.lib
 *                bcrypt.lib ntdll.lib
 */
#include <stdio.h>

#include "dartc.h"

static void print(void *context, int32_t stream, const char *text,
                  int64_t length) {
  (void)context;
  fwrite(text, 1, (size_t)length, stream == 2 ? stderr : stdout);
}

int main(int count, char **values) {
  const char *arguments[] = {"build", 0, "-o", 0};
  int32_t exit_code;
  if (count != 3) {
    fputs("Usage: example <source.dart> <output>\n", stderr);
    return 64;
  }
  arguments[1] = values[1];
  arguments[3] = values[2];
  dartc_run(4, arguments, print, 0, &exit_code);
  return exit_code;
}
