#include <stdint.h>

uint64_t parse(const unsigned char *s, uint64_t *out) {
  int negative = *s == '-';
  s += negative || *s == '+';
  int hex = s[0] == '0' && (s[1] | 32) == 'x';
  s += hex ? 2 : 0;
  unsigned int radix = hex ? 16 : 10;
  uint64_t q = hex ? UINT64_MAX / 16 : INT64_MAX / 10;
  unsigned int last = hex ? 15 : 7 + negative;
  uint64_t n = 0;
  do {
    unsigned int d = *s - '0';
    if (d > 9) {
      unsigned int alpha = (*s | 32) - 'a';
      if (!hex || alpha >= 6) return 0;
      d = alpha + 10;
    }
    if (n > q || (n == q && d > last)) return 0;
    n = n * radix + d;
  } while (*++s);
  *out = negative ? -n : n;
  return 1;
}
