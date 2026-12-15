# Repeated integer commands

Keep the [literal and fixed-coefficient controls](history.md) with their
system parser and formatter. This third pair pays for the sign, radix,
overflow and end-of-input checks inside the executable. It uses the
fixed-coefficient kernel in both languages. Each invocation reparses the
argument and computes the result. Only the four million iterations of the
recurrence enter the coefficients. The driver controls how many times
the original entry is invoked.

The masked result fits in ten decimal digits. Each line ends with a
newline. A terminal receives one line at a time. The repeated command
cannot change the input or observe a previous write. After writing one
complete buffer, the next buffer can reuse its identical lines. Short
writes advance the pointer and an unwritable descriptor waits for space.
Both controls use the same C entry and error paths. The assembly version
implements parsing, arithmetic and digit conversion by hand.

```c decimal.caller.c
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>

int64_t runSum(int64_t);
uint64_t parse(const unsigned char *, uint64_t *);

#ifdef MANUAL
char *digits(uint32_t value, char *end);
#else
static char *digits(uint32_t value, char *end) {
  *--end = '\n';
  do {
    *--end = '0' + value % 10;
    value /= 10;
  } while (value);
  return end;
}
#endif

static int emit(const char *p, size_t n) {
  while (n) {
    ssize_t k = write(1, p, n);
    if (k > 0) {
      p += k;
      n -= k;
      continue;
    }
    if (!k) errno = EIO;
    if (errno == EINTR) continue;
    if (errno == EAGAIN) {
      struct pollfd fd = {1, POLLOUT, 0};
      if (poll(&fd, 1, -1) == 1 || errno == EINTR) continue;
    }
#ifdef __linux__
    if (errno == EPIPE) return 0;
#endif
    perror("write");
    return 1;
  }
  return 0;
}

int main(int argc, char **argv) {
#ifdef __linux__
  signal(SIGPIPE, SIG_IGN);
#endif
  enum { cap = REPEATS <= 4096 / 11 ? REPEATS * 11 : 4096 };
  char bytes[cap], *end = bytes + cap, *p = end;
  size_t width = 0, need = REPEATS > 1 && isatty(1) ? cap : 11;
  for (unsigned i = 0; i < REPEATS; i++) {
    uint64_t seed;
    if (argc != 2 || !parse((const unsigned char *)argv[1], &seed)) return 1;
    uint32_t value = runSum(seed);
    char *last = p;
    p = width ? p - width : digits(value, p);
    if (p - bytes < need || i + 1 == REPEATS) {
      if (emit(p, end - p)) return 1;
      width = last - p;
      p = end;
    }
  }
  return 0;
}
```

```c decimal.kernel.c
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
```

```asm decimal.arm64.S
.text
.p2align 4
#ifdef __APPLE__
.globl _parse
_parse:
#else
.globl parse
parse:
#endif
  ldrb w2,[x0]
  cmp w2,#45
  cset w3,eq
  b.eq 1f
  cmp w2,#43
  b.ne 2f
1:
  ldrb w2,[x0,#1]!
2:
  cmp w2,#48
  b.ne 3f
  ldrb w4,[x0,#1]
  orr w4,w4,#32
  cmp w4,#120
  b.ne 3f
  ldrb w2,[x0,#2]!
  mov x4,#16
  mov x5,#0x0fffffffffffffff
  mov w6,#15
  b 4f
3:
  mov x4,#10
  mov x5,#0xcccccccccccccccc
  lsr x5,x5,#4
  add w6,w3,#7
4:
  mov x7,#0
5:
  sub w8,w2,#48
  cmp w8,#9
  b.hi 8f
6:
  cmp x7,x5
  b.hi 9f
  b.lo 7f
  cmp w8,w6
  b.hi 9f
7:
  madd x7,x7,x4,x8
  ldrb w2,[x0,#1]!
  cbnz w2,5b
  cmp w3,#0
  cneg x7,x7,ne
  str x7,[x1]
  mov w0,#1
  ret
8:
  cmp x4,#16
  b.ne 9f
  orr w8,w2,#32
  sub w8,w8,#97
  cmp w8,#5
  b.hi 9f
  add w8,w8,#10
  b 6b
9:
  mov w0,#0
  ret

.p2align 2
#ifdef __APPLE__
.globl _digits
_digits:
#else
.globl digits
digits:
#endif
  mov w2,#10
  strb w2,[x1,#-1]!
  mov w3,#0xcccd
  movk w3,#0xcccc,lsl #16
1:
  umull x4,w0,w3
  lsr x4,x4,#35
  msub w0,w4,w2,w0
  add w0,w0,#48
  strb w0,[x1,#-1]!
  mov w0,w4
  cbnz w0,1b
  mov x0,x1
  ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
```

```asm decimal.x64.S
.text
.p2align 4
.globl parse
parse:
  movzbl (%rdi),%ecx
  xor %r11d,%r11d
  cmp $45,%ecx
  sete %r11b
  je 1f
  cmp $43,%ecx
  jne 2f
1:
  inc %rdi
  movzbl (%rdi),%ecx
2:
  cmp $48,%ecx
  jne 3f
  movzbl 1(%rdi),%edx
  or $32,%edx
  cmp $120,%edx
  jne 3f
  add $2,%rdi
  movzbl (%rdi),%ecx
  mov $16,%r10d
  movabs $0x0fffffffffffffff,%r8
  mov $15,%r9d
  jmp 4f
3:
  mov $10,%r10d
  movabs $922337203685477580,%r8
  lea 7(%r11),%r9d
4:
  xor %eax,%eax
5:
  lea -48(%rcx),%edx
  cmp $9,%edx
  ja 8f
6:
  cmp %r8,%rax
  ja 9f
  jb 7f
  cmp %r9d,%edx
  ja 9f
7:
  imul %r10,%rax
  add %rdx,%rax
  inc %rdi
  movzbl (%rdi),%ecx
  test %ecx,%ecx
  jnz 5b
  test %r11d,%r11d
  jz 10f
  neg %rax
10:
  mov %rax,(%rsi)
  mov $1,%eax
  ret
8:
  cmp $16,%r10d
  jne 9f
  or $32,%ecx
  sub $97,%ecx
  cmp $5,%ecx
  ja 9f
  lea 10(%rcx),%edx
  jmp 6b
9:
  xor %eax,%eax
  ret

.p2align 4
.globl digits
digits:
  mov $0xcccccccd,%r8d
  mov %edi,%eax
  dec %rsi
  movb $10,(%rsi)
1:
  mov %eax,%edx
  imul %r8,%rdx
  shr $35,%rdx
  lea (%rdx,%rdx,4),%ecx
  add %ecx,%ecx
  sub %ecx,%eax
  add $48,%al
  dec %rsi
  movb %al,(%rsi)
  mov %edx,%eax
  test %eax,%eax
  jne 1b
  mov %rsi,%rax
  ret
.section .note.GNU-stack,"",@progbits
```
