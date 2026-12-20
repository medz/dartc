#include <stdatomic.h>
#include <stdint.h>

// The definitions live in one translation unit for the whole library.
__attribute__((visibility("hidden"))) _Atomic uint32_t gate;
