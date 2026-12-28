# Native assets and build hooks

What the [first lookup](#the-first-lookup) of a native asset costs beside C and
assembly, the [work of a hook](#the-work-of-a-hook) beside C, and where the time
of a [build with hooks](#a-build-with-hooks) goes. The programs are those of
[4590d3d4a](https://github.com/medz/dartc/commit/4590d3d4a) on an Apple M3 Max,
measured with Linux in a virtual machine there. Emulated x64 gives no useful times, so
only its bytes are here.

## The first lookup

[A program](#sources) adds the integers below its argument with `add` of a
library in `lib/` beside it. With 1 it looks up `add` and calls it once. The
controls do so with `dlopen` and `dlsym`, and tell why if there is no library.
The C keeps the function in a static variable and the assembly in a register.

The cycles on macOS are those of the whole program, the medians of 151 runs with
1 and of 5 with 200,000,000. The times on Linux are those from the start of the
process to its end, the medians of 2,001 and of 7 runs.

| Argument | dartc | C | Assembly | dartc / C |
| --- | ---: | ---: | ---: | ---: |
| 1, macOS ARM64 | 5.89 M | 5.55 M | 5.44 M | 1.06 |
| 1, Linux ARM64 | 0.203 ms | 0.198 ms | 0.203 ms | 1.03 |
| 200000000, macOS ARM64 | 607 M | 607 M | 607 M | 1.00 |
| 200000000, Linux ARM64 | 169 ms | 169 ms | 169 ms | 1.00 |

On macOS dartc names 26 more functions of the system, among them those that
refuse another library that `DYLD_*` variables put in its place. dyld binds each
at the start. The C needs 5.82 M cycles when it names them too. Without an asset
the program takes 5.24 M cycles and the C 4.90 M, and on Linux, where it then needs
no dynamic loader, 0.088 ms and 0.179 ms.

The most memory on macOS is 1.62 MB, 1.59 MB and 1.57 MB.

| dartc / C / assembly | macOS ARM64 | Linux ARM64 | Linux x64 |
| --- | ---: | ---: | ---: |
| Code | 19,520 / 328 / 272 | 30,138 / 2,468 / 2,114 | 32,067 / 2,133 / 1,810 |
| File | 49,817 / 33,776 / 33,608 | 33,088 / 70,744 / 70,624 | 34,800 / 16,280 / 16,024 |

The code on macOS is `__text`, and on Linux the text that `size` tells. That of
dartc has all that the program needs, while the controls call the C library.

## The work of a hook

The hook of [prebuilt](../test/hooks/prebuilt) starts no other process. It reads
its input, picks the library for the target, checks that it exists and writes its
output. [The C](#sources) parses the same JSON with the same checks of its syntax,
finds the same members and writes the same bytes but for the time of day. Both are
whole processes, the medians of 101 runs on macOS and of 1,001 on Linux.

| | dartc | C | dartc / C |
| --- | ---: | ---: | ---: |
| macOS ARM64 | 6.92 M cycles, 2.0 MB | 6.45 M cycles, 1.7 MB | 1.07 |
| Linux ARM64 | 0.260 ms, 4.7 MB | 0.201 ms, 1.1 MB | 1.29 |
| Code, macOS ARM64 | 215,300 | 3,492 | |
| File, macOS ARM64 / Linux ARM64 / x64 | 361,572 / 484,488 / 486,280 | 35,432 / 71,672 / 17,064 | |

The hook has all of `package:hooks` and `package:code_assets`, which check every
member of the input and of the output against their schema. The C checks only what
it reads. On Linux half of the difference is the first page of the heap, for which
the system clears 2 MiB. Without huge pages the hook needs 0.03 ms less and 0.7 MB.
There is no assembly control.

## A build with hooks

dartc compiles the hooks of a program for the machine that builds. All of them
are one program, since most of each is `package:hooks` and
`package:native_toolchain_c`. The hook of [c_add](../test/hooks/c_add) compiles
one file of C. The second program depends on prebuilt as well. The times are the
medians of three runs while other builds ran, before the change that joined them and
after it. On Linux GCC stands in for clang. The compilers there are of cb8b6236a, and
of 601be8c67 with the change.

| Build | Each hook by itself | All in one program |
| --- | ---: | ---: |
| c_add, nothing kept, macOS ARM64 | 7.04 s, 416 MB | 7.14 s, 410 MB |
| c_add, nothing kept, Linux ARM64 | 7.12 s | 7.39 s |
| c_add and prebuilt, nothing kept, macOS ARM64 | 9.27 s, 410 MB | 7.16 s, 421 MB |
| c_add and prebuilt, nothing kept, Linux ARM64 | 9.59 s | 7.44 s |
| the same after another package joined the configuration, macOS ARM64 | 9.27 s | 0.22 s |
| the same with all outputs reused, macOS ARM64 | 0.22 s | 0.21 s |

`dart build cli` takes 1.5 s for the first program and 1.9 s for the second.

The hook of c_add is compiled once, with every optimization, and kept in the
workspace. That is 6.9 s of the first line, the program itself 0.2 s, and the hook
with its C compiler 0.13 s. The time of the compiler is spread over all its work:
27 % reads bodies into MIR, 26 % optimizes them, 16 % selects and writes the
machine code, 15 % resolves the sources, and the collector has 17 % of all.
`--no-optimize` would save 1.7 s of it, but the hook would then not have the
speed of C.

## Sources

`add.c` is the library. On macOS build and run them so, and on Linux with
`-fPIC` in place of the install name and `-ffunction-sections -Wl,--gc-sections`
in place of `-dead_strip`:

```sh
cc -O2 -g0 -shared -install_name @rpath/libadd.dylib add.c -o lib/libadd.dylib
cc -O2 -g0 -Wl,-dead_strip control.c -o c
cc -Wl,-dead_strip arm64.S -o assembly
dartc build --no-hooks --asset package:example/add=lib/libadd.dylib \
  program.dart -o dart/program
dart/program 1 && ./c 1 && ./assembly 1
cc -O2 -g0 -Wl,-dead_strip hook.c -o hook
./hook --config=input.json
```

The programs print 0 for 1, and 19999999900000000 for 200,000,000. The input of
the hook is the `input.json` that a build leaves in `.dart_tool/dartc/hooks/`.

```dart program.dart
import 'dart:ffi';

@Native<Int64 Function(Int64, Int64)>(assetId: 'package:example/add')
external int add(int x, int y);

void main(List<String> arguments) {
  final n = int.parse(arguments.single);
  var sum = 0;
  for (var i = 0; i < n; i++) {
    sum = add(sum, i);
  }
  print(sum);
}
```

```c add.c
#include <stdint.h>
int64_t add(int64_t x, int64_t y) {
  return (int64_t)((uint64_t)x + (uint64_t)y);
}
```

```c control.c
#include <dlfcn.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>

#ifdef __APPLE__
#define LIBRARY "@executable_path/./lib/libadd.dylib"
#else
#define LIBRARY "$ORIGIN/lib/libadd.so"
#endif

typedef int64_t (*Add)(int64_t, int64_t);
static Add bound;

static __attribute__((noinline, cold)) Add bind(void) {
  void *library = dlopen(LIBRARY, RTLD_LAZY | RTLD_LOCAL);
  void *address = library ? dlsym(library, "add") : NULL;
  if (!address) {
    fprintf(stderr, "%s\n", dlerror());
    exit(1);
  }
  return bound = (Add)address;
}

int main(int count, char **arguments) {
  char *end;
  if (count != 2) return 1;
  int64_t n = strtoll(arguments[1], &end, 10), sum = 0;
  if (end == arguments[1] || *end) return 1;
  for (int64_t i = 0; i < n; i++) {
    Add add = bound;
    sum = (add ? add : bind())(sum, i);
  }
  printf("%" PRId64 "\n", sum);
  return 0;
}
```

```asm arm64.S
#ifdef __APPLE__
#define NAME(name) _##name
#define PAGE(register, name) adrp register, name@PAGE
#define LOW(name) name@PAGEOFF
#define STRINGS .cstring
#define LIBRARY "@executable_path/./lib/libadd.dylib"
#define MODE 5 /* RTLD_LAZY | RTLD_LOCAL */
#else
#define NAME(name) name
#define PAGE(register, name) adrp register, name
#define LOW(name) :lo12:name
#define STRINGS .section .rodata
#define LIBRARY "$ORIGIN/lib/libadd.so"
#define MODE 1
#endif

/* x19 has the count that is left, x20 the next argument, x21 the sum and x22
   the function, which nothing else needs. */
.text
.globl NAME(main)
.p2align 4
NAME(main):
  stp x29, x30, [sp, #-80]!
  mov x29, sp
  stp x19, x20, [sp, #16]
  stp x21, x22, [sp, #32]
  cmp w0, #2
  b.ne Lfail
  ldr x9, [x1, #8]
  mov x19, #0
  mov x11, #10
  ldrb w10, [x9], #1
1:
  sub w10, w10, #'0'
  cmp w10, #9
  b.hi Lfail
  smulh x12, x19, x11
  cbnz x12, Lfail
  mul x19, x19, x11
  adds x19, x19, x10
  b.vs Lfail
  ldrb w10, [x9], #1
  cbnz w10, 1b
  mov x20, #0
  mov x21, #0
  cbz x19, 3f
  PAGE(x0, Llibrary)
  add x0, x0, LOW(Llibrary)
  mov w1, #MODE
  bl NAME(dlopen)
  cbz x0, Lmissing
  PAGE(x1, Lsymbol)
  add x1, x1, LOW(Lsymbol)
  bl NAME(dlsym)
  cbz x0, Lmissing
  mov x22, x0
  mov x0, #0
2:
  mov x1, x20
  add x20, x20, #1
  blr x22
  cmp x20, x19
  b.ne 2b
  mov x21, x0
3:
  add x1, sp, #80
  mov w10, #'\n'
  strb w10, [x1, #-1]!
  cmp x21, #0
  cneg x9, x21, mi
  mov x11, #10
4:
  udiv x12, x9, x11
  msub x10, x12, x11, x9
  add w10, w10, #'0'
  strb w10, [x1, #-1]!
  mov x9, x12
  cbnz x9, 4b
  tbz x21, #63, 5f
  mov w10, #'-'
  strb w10, [x1, #-1]!
5:
  add x2, sp, #80
  sub x2, x2, x1
  mov w0, #1
  bl NAME(write)
  mov w0, #0
Lend:
  ldp x19, x20, [sp, #16]
  ldp x21, x22, [sp, #32]
  ldp x29, x30, [sp], #80
  ret
Lmissing:
  bl NAME(dlerror)
  bl NAME(puts)
Lfail:
  mov w0, #1
  b Lend

STRINGS
Llibrary: .asciz LIBRARY
Lsymbol: .asciz "add"
#ifndef __APPLE__
.section .note.GNU-stack, "", %progbits
#endif
```

```asm x64.S
/* rbx has the count that is left, r12 the next argument, r13 the sum and r14
   the function, which nothing else needs. */
.text
.globl main
.p2align 4
main:
  push %rbx
  push %r12
  push %r13
  push %r14
  sub $40, %rsp
  cmp $2, %edi
  jne .Lfail
  mov 8(%rsi), %r9
  xor %ebx, %ebx
  movzbl (%r9), %eax
1:
  sub $'0', %eax
  cmp $9, %eax
  ja .Lfail
  imul $10, %rbx, %rbx
  jo .Lfail
  add %rax, %rbx
  jo .Lfail
  inc %r9
  movzbl (%r9), %eax
  test %eax, %eax
  jnz 1b
  xor %r12d, %r12d
  xor %r13d, %r13d
  test %rbx, %rbx
  jz 3f
  lea .Llibrary(%rip), %rdi
  mov $1, %esi /* RTLD_LAZY | RTLD_LOCAL */
  call dlopen@PLT
  test %rax, %rax
  jz .Lmissing
  mov %rax, %rdi
  lea .Lsymbol(%rip), %rsi
  call dlsym@PLT
  test %rax, %rax
  jz .Lmissing
  mov %rax, %r14
  xor %eax, %eax
2:
  mov %rax, %rdi
  mov %r12, %rsi
  inc %r12
  call *%r14
  cmp %rbx, %r12
  jne 2b
  mov %rax, %r13
3:
  lea 39(%rsp), %rsi
  movb $'\n', (%rsi)
  mov %r13, %rax
  neg %rax
  cmovs %r13, %rax
  mov $10, %ecx
4:
  xor %edx, %edx
  div %rcx
  add $'0', %edx
  dec %rsi
  mov %dl, (%rsi)
  test %rax, %rax
  jnz 4b
  test %r13, %r13
  jns 5f
  dec %rsi
  movb $'-', (%rsi)
5:
  lea 40(%rsp), %rdx
  sub %rsi, %rdx
  mov $1, %edi
  call write@PLT
  xor %eax, %eax
.Lend:
  add $40, %rsp
  pop %r14
  pop %r13
  pop %r12
  pop %rbx
  ret
.Lmissing:
  call dlerror@PLT
  mov %rax, %rdi
  call puts@PLT
.Lfail:
  mov $1, %eax
  jmp .Lend

.section .rodata
.Llibrary: .asciz "$ORIGIN/lib/libadd.so"
.Lsymbol: .asciz "add"
.section .note.GNU-stack, "", @progbits
```

```c hook.c
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

typedef struct Value Value;
struct Value {
  enum { NONE, NUMBER, TRUE, FALSE, TEXT, LIST, MAP } kind;
  char *text; /* of a text or a number */
  char *key;
  Value *first, *next;
};

static _Noreturn void fail(const char *format, ...) {
  va_list arguments;
  va_start(arguments, format);
  vfprintf(stderr, format, arguments);
  fputc('\n', stderr);
  exit(1);
}

static void *take(size_t bytes) {
  void *result = calloc(1, bytes);
  if (!result) fail("Out of memory.");
  return result;
}

static char *at;

static void space(void) {
  while (*at == ' ' || *at == '\n' || *at == '\r' || *at == '\t') at++;
}

static void expect(char c) {
  space();
  if (*at++ != c) fail("Expected %c.", c);
}

static unsigned hex(void) {
  unsigned value = 0;
  for (int i = 0; i < 4; i++) {
    char c = *at++;
    unsigned digit = c >= '0' && c <= '9' ? c - '0'
      : (c | 32) >= 'a' && (c | 32) <= 'f' ? (c | 32) - 'a' + 10 : 16;
    if (digit > 15) fail("Not a hexadecimal digit.");
    value = value * 16 + digit;
  }
  return value;
}

/* Unescapes in place, since no text gets longer. */
static char *text(void) {
  expect('"');
  char *start = at, *to = at;
  for (;;) {
    unsigned char c = *at++;
    if (c == '"') break;
    if (c < ' ') fail("A control character in a text.");
    if (c != '\\') {
      *to++ = c;
      continue;
    }
    char escaped = *at++;
    const char *known = "\"\\/bfnrt", *found = strchr(known, escaped);
    if (escaped && found) {
      *to++ = "\"\\/\b\f\n\r\t"[found - known];
      continue;
    }
    if (escaped != 'u') fail("Not an escape.");
    unsigned unit = hex();
    if (unit >= 0xD800 && unit < 0xDC00 && at[0] == '\\' && at[1] == 'u') {
      at += 2;
      unit = 0x10000 + ((unit - 0xD800) << 10) + (hex() - 0xDC00);
      *to++ = 0xF0 | unit >> 18;
      *to++ = 0x80 | (unit >> 12 & 63);
      *to++ = 0x80 | (unit >> 6 & 63);
      *to++ = 0x80 | (unit & 63);
    } else if (unit < 0x80) {
      *to++ = unit;
    } else if (unit < 0x800) {
      *to++ = 0xC0 | unit >> 6;
      *to++ = 0x80 | (unit & 63);
    } else {
      *to++ = 0xE0 | unit >> 12;
      *to++ = 0x80 | (unit >> 6 & 63);
      *to++ = 0x80 | (unit & 63);
    }
  }
  *to = 0;
  return start;
}

static Value *value(void) {
  Value *result = take(sizeof(Value));
  space();
  if (*at == '"') {
    result->kind = TEXT;
    result->text = text();
  } else if (*at == '{' || *at == '[') {
    char end = *at++ == '{' ? '}' : ']';
    result->kind = end == '}' ? MAP : LIST;
    Value **last = &result->first;
    space();
    if (*at == end) {
      at++;
      return result;
    }
    for (;;) {
      char *key = NULL;
      if (end == '}') {
        key = text();
        expect(':');
      }
      *last = value();
      (*last)->key = key;
      last = &(*last)->next;
      space();
      if (*at == ',') {
        at++;
        continue;
      }
      expect(end);
      break;
    }
  } else if (!strncmp(at, "true", 4)) {
    result->kind = TRUE;
    at += 4;
  } else if (!strncmp(at, "false", 5)) {
    result->kind = FALSE;
    at += 5;
  } else if (!strncmp(at, "null", 4)) {
    at += 4;
  } else {
    char *end;
    strtod(at, &end);
    if (end == at) fail("Not a value.");
    result->kind = NUMBER;
    size_t length = end - at;
    result->text = memcpy(take(length + 1), at, length);
    at = end;
  }
  return result;
}

static Value *find(Value *map, const char *key, int kind) {
  if (map->kind == MAP) {
    for (Value *each = map->first; each; each = each->next) {
      if (!strcmp(each->key, key)) {
        if (each->kind != kind) break;
        return each;
      }
    }
  }
  fail("No %s of the right type.", key);
}

static char *readAll(const char *path) {
  struct stat about;
  FILE *file = fopen(path, "rb");
  if (!file || fstat(fileno(file), &about)) fail("Cannot read %s.", path);
  char *bytes = take(about.st_size + 1);
  if (fread(bytes, 1, about.st_size, file) != (size_t)about.st_size) {
    fail("Cannot read %s.", path);
  }
  fclose(file);
  return bytes;
}

static void quote(FILE *out, const char *text) {
  fputc('"', out);
  for (; *text; text++) {
    unsigned char c = *text;
    if (c == '"' || c == '\\') fprintf(out, "\\%c", c);
    else if (c < ' ') fprintf(out, "\\u%04x", c);
    else fputc(c, out);
  }
  fputc('"', out);
}

int main(int count, char **arguments) {
  if (count != 2 || strncmp(arguments[1], "--config=", 9)) {
    fail("No --config.");
  }
  at = readAll(arguments[1] + 9);
  Value *input = value();
  space();
  if (*at) fail("More than a value.");
  Value *config = find(input, "config", MAP);
  Value *code = find(find(config, "extensions", MAP), "code_assets", MAP);
  Value *types = find(config, "build_asset_types", LIST);
  if (types->first == NULL) fail("No code assets are asked for.");
  const char *root = find(input, "package_root", TEXT)->text;
  const char *system = find(code, "target_os", TEXT)->text;
  const char *architecture = find(code, "target_architecture", TEXT)->text;
  const char *package = find(input, "package_name", TEXT)->text;
  const char *output = find(input, "out_file", TEXT)->text;
  find(input, "out_dir_shared", TEXT);
  char library[4096], id[1024];
  snprintf(library, sizeof library, "%snative/%s_%s/add.bin", root, system,
    architecture);
  snprintf(id, sizeof id, "package:%s/prebuilt.dart", package);
  struct stat about;
  if (stat(library, &about)) fail("%s does not exist.", library);
  char when[32];
  time_t now = time(NULL);
  strftime(when, sizeof when, "%Y-%m-%d %H:%M:%S.000", localtime(&now));
  FILE *out = fopen(output, "wb");
  if (!out) fail("Cannot write %s.", output);
  fputs("{\n  \"assets\": [\n    {\n      \"encoding\": {\n"
    "        \"file\": ", out);
  quote(out, library);
  fputs(",\n        \"id\": ", out);
  quote(out, id);
  fputs(",\n        \"link_mode\": {\n"
    "          \"type\": \"dynamic_loading_bundle\"\n        }\n      },\n"
    "      \"type\": \"code_assets/code\"\n    }\n  ],\n"
    "  \"assets_for_linking\": {},\n  \"dependencies\": [\n    ", out);
  quote(out, library);
  fputs("\n  ],\n  \"status\": \"success\",\n  \"timestamp\": ", out);
  quote(out, when);
  fputs("\n}", out);
  if (fclose(out)) fail("Cannot write %s.", output);
  return 0;
}
```
