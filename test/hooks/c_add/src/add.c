#include <stdint.h>

#ifdef _WIN32
// A DLL gives only what the source names.
__declspec(dllexport)
#endif
int64_t add(int64_t x, int64_t y) { return x + y; }
