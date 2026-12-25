#include <stdint.h>
#include <valgrind/memcheck.h>

/* Memcheck treats a secret as memory that nobody wrote. It reports every branch
   and every address that depends on it, whether or not another secret would
   have led elsewhere. */
void hide(uint8_t *bytes, int64_t length) {
  VALGRIND_MAKE_MEM_UNDEFINED(bytes, length);
}
