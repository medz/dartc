// What code of C needs of a linker for Windows, in the forms that the compilers
// of Microsoft, LLVM and GCC give it.
#include <math.h>
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <windows.h>

extern int shared_table[];
int from_other(int x);

int counter = 5;
static char zeros[100000];
static long long untouched[2100] = {7};
static int twice(int x) { return x * 2; }
static int square(int x) { return x * x; }
static int (*const operations[])(int) = {twice, square, from_other};
static int *middle = &shared_table[2];

int via_table(int operation, int x) { return operations[operation](x); }
int via_pointer(void) { return *middle + middle[1]; }

int fill(int x) {
  memset(zeros, x, sizeof zeros);
  return zeros[0] + zeros[sizeof zeros - 1] + counter++;
}

int is_untouched(void) {
  for (int i = 1; i < 2100; i++) {
    if (((volatile long long *)untouched)[i]) return 0;
  }
  return ((volatile long long *)untouched)[0] == 7;
}

const char *name_of(int x) {
  switch (x) {
  case 0: return "zero";
  case 1: return "one";
  case 2: return "two";
  case 3: return "three";
  case 4: return "four";
  case 5: return "five";
  case 6: return "six";
  default: return "many";
  }
}

int choose(int x, int y) {
  switch (x) {
  case 0: return from_other(y);
  case 1: return square(y) + counter;
  case 2: return (int)strlen(name_of(y));
  case 3: return y / 3;
  case 4: return abs(y);
  case 5: return via_pointer() - y;
  case 6: {
    void *memory = malloc(y);
    free(memory);
#ifdef _MSC_VER
    // Only an import library tells where this is.
    if (MulDiv(y, 2, 7) != 1) return 0;
#endif
    return memory && GetCurrentProcessId();
  }
  default: return -1;
  }
}

double power(double x, double y) { return pow(x, y); }
int call_back(int (*function)(int), int x) { return function(x) + 1; }

// More than a page of variables, which the stack has to grow for first.
int takes_much(int x) {
  volatile char bytes[200000];
  bytes[0] = (char)x;
  bytes[sizeof bytes - 1] = (char)(x + 1);
  return bytes[0] + bytes[sizeof bytes - 1];
}

// Where compilers check that nothing wrote past the variables.
int is_guarded(const char *text) {
  char copy[64];
  strcpy(copy, text);
#ifdef _MSC_VER
  extern uintptr_t __security_cookie;
  if (__security_cookie == 0x2b992ddfa232) return 0;
#endif
  return !strcmp(copy, text);
}

static jmp_buf end;
static int left;

static void deep(int x) {
#ifdef _MSC_VER
  __try {
    if (x == 0) longjmp(end, 42);
    deep(x - 1);
  } __finally {
    left++;
  }
#else
  if (x == 0) longjmp(end, 42);
  deep(x - 1);
  left++;
#endif
}

// 42, and how many of four frames did what they do when they are left.
int jumps(void) {
  left = 0;
  int result = setjmp(end);
  if (result == 0) deep(3);
  return result * 10 + left;
}

int fails(void) {
#ifdef _MSC_VER
  __try {
    RaiseException(5, 0, 0, 0);
  } __except (GetExceptionCode() == 5) {
    return 1;
  }
  return 0;
#else
  return 1;
#endif
}

// Nobody flushes this but the system.
void tell(const char *text) {
#ifdef _MSC_VER
  printf("%s %d", text, counter);
#else
  fputs(text, stdout);
#endif
}
