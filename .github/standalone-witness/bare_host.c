// A freestanding C caller has no allocator, pthreads, CRT or ld.so.
// The kernel enters on an aligned stack. Supply a normal C call frame and
// run the fini array, which is part of the enclosing host's ELF contract.
#include "roots.h"
typedef void (*hook)(void);
extern hook __fini_array_start[], __fini_array_end[];
static unsigned long sum(unsigned long n, unsigned long seed) {
  for (; n; n--) seed = seed * 31 + n;
  return seed;
}

long check(void) {
  const unsigned long n = 8000000, count = 7812;
  const unsigned long value = sum(n, 0) + sum(n + 1, 1) + count*(count+1)/2;
  if (dependent(n, 65536) != 16 || independent(n, 81) != 9) return 10;
  if ((unsigned long)alongside(n, count) != value) return 11;
  if (__fini_array_end - __fini_array_start != 1) return 12;
  for (hook *i = __fini_array_end; i != __fini_array_start; ) (*--i)();
  return 0;
}

#ifdef __aarch64__
__asm__(".text\n.global _start\n_start:\n mov x29,xzr\n bl check\n mov x8,94\n svc #0\n brk #0");
#else
__asm__(".text\n.global _start\n_start:\n xorl %ebp,%ebp\n call check\n movq %rax,%rdi\n movl $231,%eax\n syscall\n ud2");
#endif
