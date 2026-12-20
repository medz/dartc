#include <stdint.h>

// Check unsigned overflow on every update. Decimal also has a bound on
// the final magnitude. Leading zeros are unrestricted in either radix.
int parse(const unsigned char *s, uint64_t *result) {
  int negative = (*s == '-');
  s += negative || *s == '+';
  uint64_t n=0;
  if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) {
    s += 2;
    do {
      unsigned digit = *s - '0';
      if (digit > 9) {
        unsigned letter = (*s | 32) - 'a';
        if (letter > 5) return 0;
        digit = letter + 10;
      }
      if (n >> 60) return 0;
      n = 16*n + digit;
    } while (*++s);
  } else {
    do {
      unsigned digit = *s - '0';
      if (digit > 9 || __builtin_mul_overflow(n,10,&n)
          || __builtin_add_overflow(n,digit,&n)) return 0;
    } while (*++s);
    if (n > (uint64_t)INT64_MAX + negative) return 0;
  }
  *result = negative ? 0-n : n;
  return 1;
}
