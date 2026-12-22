#include <stdint.h>
#include <stdio.h>

int64_t settled(int64_t n);

int main(void) {
  printf("%lld %lld %lld %lld\n", (long long)settled(5), (long long)settled(0),
         (long long)settled(-7), (long long)settled(INT64_MIN + 1));
  return 0;
}
