# Compiling a call to dart:math.sqrt

`double root(double x) => sqrt(x)` exports the C signature `double root(double)`.
The C caller supplies each input at run time. The public declaration converts
its argument to a double, preserves negative zero and returns NaN for negative
inputs and NaN. The SSA front end implements that operation for resolved
`dart:math.sqrt` calls on known doubles and integers. An integer argument
needs a signed conversion to double before the square root. [Public contract](../../src/sdk/std/lib/math/math.dart#L229-L243) · [Dart export](../../test/driver/math_sqrt.dart) · [C caller](../../test/driver/math_sqrt.c)

## Artifacts and native execution

The baseline is `74e50ab54bc3bdef7b49932fa5630ea50f22c6b6`. Both compilers
were built with Dart 3.14.0 and `tool/build.dart`. Both used the same source,
target, C ABI and `--kind=object --experimental-ssa` flags. Each table entry
gives whole-file bytes / text-section bytes. Each result held with and without
`--no-simplify-mir`.

| Target | Baseline object | Candidate object | Baseline C executable | Candidate C executable |
| --- | ---: | ---: | ---: | ---: |
| macOS ARM64 | 115,104 / 52,992 | 344 / 8 | 117,144 / 53,136 | 33,544 / 152 |
| Linux ARM64 | 126,792 / 53,044 | 126,792 / 53,044 | 143,280 / 53,444 | 143,280 / 53,444 |
| Linux x64 | 120,120 / 56,056 | 120,120 / 56,056 | 96,880 / 56,376 | 96,880 / 56,376 |

The baseline already used a hardware square root on all three targets. Its
ARM64 body loaded the operand from a Dart frame and stored the result back.
Linux x64 used `sqrtsd`. The baseline macOS object also imported 12 runtime
symbols, including `mmap`, `pthread_mutex_lock` and `write`. The new macOS
object exports `_root` directly in the C calling convention. It has no imports,
data or relocations. The other 336 bytes describe the Mach-O object and its
symbol. The linked C caller uses libSystem for its own parsing and output.

```asm
fsqrt d0, d0
ret
```

The ownership contract requires the new backend to emit `root` and rejects
legacy emission. Both MIR modes produced the same object, SHA-256
`eedfcbbd0fb8a747e4932f2c273c807f90d24bbec7141ca3d530050c40505ea6`.
The Linux backends produced byte-identical objects and linked callers before
and after. The callers ran on Apple Silicon, in a Linux ARM64 VM and under
Linux x64 emulation. Inputs included a non-square, both signs of zero, a
negative finite number, NaN, both infinities and the smallest positive
subnormal. The last input returned exactly `0x1p-537`. Replacing the square
root with a same-size no-op made the caller return 9 for 9 and −4 for −4.

A second library exports an interleaved double / signed 32-bit integer /
double signature. It calls a user function also named `sqrt`, performs two
stateful Dart calls and uses the first result after the second call. The C
caller observed `25 3 3 2` in both modes. The object measured 1,184 bytes
with MIR optimization off and 1,176 bytes with it on. [Mixed arguments](../../test/driver/math_sqrt_calls.dart) · [Native checks](../../test/driver/math_sqrt_test.dart) · [AAPCS64 register and parameter rules](https://github.com/ARM-software/abi-aa/blob/main/aapcs64/aapcs64.rst#parameter-passing)

The fixture now also exports `getterRoot`, which takes the square root of a
top-level `double` getter returning 4.0. The getter and its caller use the
declared floating-point return register, `d0`. The C caller reads
`25 3 3 2 2` in both MIR modes. With the extra export and getter body, the
object measures 1,248 bytes with MIR off. Inlining the counter setter reduces
the optimized object to 1,208 bytes. [Getter regression](https://github.com/medz/dartc/issues/328)

In the standalone reproducer, `main` discards the result of `f()`.
LLDB stopped immediately after its return. On v0.6.2 one run read
`2.2227587494850775e-162` from `d0`. With the resolved getter signature,
both modes emit the call followed by `fsqrt d0, d0`, and LLDB reads exactly
`2.0`. [Top-level getter invocation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13967-L13975)

## Native call and compiler cost

On macOS 27.2.1 ARM64, an Apple Clang 21 caller summed 1,048,576 calls with
256 runtime inputs after 65,536 warmup calls. The same C object was linked to
each optimized Dart object. Each of 12 rounds per seed ran the baseline twice
and the candidate once in shuffled order. Warmup and final checksums matched
in every round. Each process used the default floating-point environment.
[Timing caller](math_sqrt.c)

| Input seed | Baseline ns/call | Candidate ns/call | Median paired change | Median baseline repeat variation |
| --- | ---: | ---: | ---: | ---: |
| 42 | 15.727 | 0.743 | −95.25% | 0.59% |
| 307, held out | 15.652 | 0.743 | −95.22% | 0.64% |

For seed 307, median elapsed time including process launch and output went
from 19.63 ms to 2.98 ms. Median process peak RSS went from 1,808 KiB to
1,776 KiB. These measurements cover repeated independent inputs crossing
the C export. Programs that already own an isolate or call other math
operations have a different cost.

One host `tool/build.dart` run per revision reported 50.6 s before and
51.8 s after. Both standalone compilers were 15,777,270 bytes. Single builds
do not establish a compiler timing trend.

## A stateful library entry

For comparison, a C caller supplied two integers to a Dart export that created
`Random(seed)` and returned `r.nextInt(bound) * bound + r.nextInt(bound)`
using that same instance. On macOS ARM64 the two compilers emitted identical
231,984-byte objects with 102,480 bytes of text. Both linked callers were
183,448 bytes and returned 8,758 for `(42, 100)` and 21 for `(-7, 31)`.
Those numbers identify the measured build. The public factory allows the
random sequence to change between releases. The existing path supplies the
generator and its mutable state. Only the public math declaration and the
scalar square-root operation are needed for the standalone `root` body.
Other math programs and the Linux builds still use the shared SDK patches.
[Random contract](../../src/sdk/std/lib/math/random.dart) · [Stateful factory issue](https://github.com/medz/dartc/issues/256)

## Reproduce

Build and save the baseline compiler before switching revisions. On macOS,
run the following with each compiler and a separate output directory. Add
`--no-simplify-mir` to repeat with MIR optimization off.

```sh
"$compiler" test/driver/math_sqrt.dart --experimental-ssa --target=macos-arm64 \
  --kind=object --header="$out/math_sqrt.h" -o "$out/math_sqrt.o"
clang -Oz -I"$out" test/driver/math_sqrt.c "$out/math_sqrt.o" \
  -Wl,-dead_strip -o "$out/caller"
"$out/caller" 9 2 0 -0 -4 nan inf -inf 0x1p-1074
wc -c "$out/math_sqrt.o" "$out/caller"
size -m "$out/math_sqrt.o" "$out/caller"
otool -tv "$out/math_sqrt.o"
nm -u "$out/math_sqrt.o"
```

To repeat the call timing, compile `bench/native/math_sqrt.c` once with
`clang -O2 -I"$out" -c`. Link that C object with each version of
`math_sqrt.o` using `-Wl,-dead_strip`, and pass the seed as its sole argument.
Each run prints nanoseconds per call and both checksums.

For Linux, select `linux-arm64` or `linux-x64`, then link in the matching
GCC environment with `gcc -Os` and `-Wl,--gc-sections`. Run the same caller
and use `size -A` to read the ELF text sizes.
