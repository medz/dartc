# Ordinary objects and virtual calls on macOS ARM64

The executable constructs two counters with equal initial contents, mutates
one through an alias and checks identity. It calls an override directly and
through a base-typed parameter that receives either class in the same binary.
A side-effecting receiver and arguments leave the trace `1234`. The missing
method's named argument runs before its positional argument. The handler reads
the public invocation and returns `43`. Both MIR modes match the official
Dart output for both command lines. The pre-existing override fixture also
runs under strict SSA in both modes.
[Dart program](../../test/programs/classes/objects_keep_identity_across_calls.dart) · [Native ownership and execution](../../test/driver/object_calls_test.dart)

Generative construction supplies fresh identity. A constructor initializes
its own fields and executes the superinitializer before its body. Dispatch
uses the actual receiver and preserves lexical argument evaluation, including
the order of interleaved named and positional arguments.
[Construction and identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4154-L4160) · [Initializer order](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4475-L4508) · [Method lookup and missing invocation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L14568-L14630) · [Argument order](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.17/named-arguments-anywhere/feature-specification.md#L130-L139) · [Public Invocation getters](../../src/sdk/std/lib/core/invocation.dart#L63-L99)

## Native output

Measurements used Dart 3.14.0, macOS 27.2.1 ARM64 and Apple Clang 21. The
baseline is `81697db39cb37529e7419be587e50b3f5f2043db` compiling the same
sources with the same options. Its normal CLI reports `legacy` for both
executables. The candidate reports `ssa` with fallback disabled. Each cell
gives whole-file bytes / `__text` bytes. The baseline produced the same sizes
in both MIR modes.

| Artifact | Baseline | SSA, MIR off | SSA, MIR on |
| --- | ---: | ---: | ---: |
| Complete executable | 181028 / 109248 | 33172 / 1752 | 33172 / 1404 |
| Existing override executable | 98930 / 53296 | 33170 / 1220 | 33138 / 832 |
| Known receiver, C object | 115304 / 52996 | 512 / 164 | 448 / 104 |
| Variable receiver, C object | 115896 / 53216 | 656 / 312 | 560 / 212 |
| Known receiver, linked caller | 117064 / 53076 | 33464 / 244 | 33464 / 184 |
| Variable receiver, linked caller | 117064 / 53296 | 33464 / 392 | 33464 / 292 |

The two C objects export the same `exercise(int64_t value, int64_t choice)`.
Both call `throughBase` in the imported Dart library. A negative choice picks
the base implementation in the variable case. The C caller observes
`14 24` for the two choices and `24 24` in the known case. The linked caller
was built with `clang -O2 -Wl,-dead_strip`.
[Known](../../test/driver/object_calls/known.dart) · [Variable](../../test/driver/object_calls/variable.dart) · [Caller](../../test/driver/object_calls/caller.c)

With MIR on, the known call initializes a field in its frame and calls the
imported helper. The helper branches directly to the override, which loads the
field and adds the argument and 10. The variable case has one branch on the C
input to construct the object and a separate `ldr`, `cmp`, `b.ge` on its tag
inside the helper. The class split survives independent compilation of the
caller. Both candidate objects contain only `__text` and export only
`_exercise`, with zero undefined symbols. The baseline known object had 11260
bytes of read-only constants, 10968 bytes of data constants and 6584 bytes of
data. Its twelve imports included heap mapping, stack discovery and the host
entry mutex. Mach-O segment alignment makes the final linked sizes equal
despite the different instruction counts.

In the complete executable the constant data in `__TEXT` falls from 25520 to
29 bytes, the 28696 bytes of `__DATA_CONST,__const` disappear, and zero-fill
storage falls from 6616 to 8 bytes for the trace. Its six libSystem imports
support console output and errors. Direct calls and the public argument views
use no heap or runtime lookup support. This representation costs a frame slot
per construction site and can generate separate callee bodies for different
receiver sets. It applies to references borrowed for the lifetime of the call.

## Execution and compiler cost

The C benchmark runs 1048576 calls over 256 pseudorandom input pairs.
The expected sum is checked outside the timed interval. Each seed has seven
randomized baseline, repeat-baseline and candidate triplets after warmup.
Seed 914791 was held out from development. Times are median ns per call.
[Benchmark caller](object_calls.c)

| Receiver | Seed | Baseline | Repeat | SSA | SSA min–max |
| --- | ---: | ---: | ---: | ---: | ---: |
| Known | 17 | 15.336 | 15.366 | 1.976 | 1.97–2.02 |
| Known | 914791 | 15.386 | 15.497 | 1.975 | 1.97–1.99 |
| Variable | 17 | 19.804 | 19.980 | 3.237 | 3.15–3.67 |
| Variable | 914791 | 20.169 | 20.202 | 3.424 | 3.32–3.81 |

A separate one-second `sample` profile of the variable workload on seed
914791 found the baseline spending time in host-entry mutex lock/unlock and
stack discovery. The candidate's most frequent leaf was the generated
`exercise` range (533 samples). The profiling runs increased `CALLS` to
`1 << 27` and `1 << 29`, respectively.

Across nine randomized triplets, compiling the complete source with the
normal CLI took median 822.6 / 828.3 / 380.1 ms (baseline / repeat / SSA).
Median peak RSS was 219.47 / 219.47 / 174.78 MiB. Launching the resulting
program with one argument took 2.18 / 2.18 / 2.10 ms with peak RSS
1.89 / 1.89 / 1.59 MiB. The launch time difference is within repeat noise.
One `tool/build.dart` build of the compiler itself took 53.1 s and produced
15826518 bytes at baseline. The candidate took 49.6 s and produced 15892182
bytes, an increase of 65664 bytes.

Six fresh processes per cell resolved the inputs and SDK ASTs before timing
`pub/` generation through the complete artifact. Each result matched the
normal CLI byte for byte. Cells give median milliseconds / phase peak RSS
in MiB / growth from phase entry in MiB. The baseline fell back before it
could generate these artifacts in `pub/`.
[Phase probe](../compiler/linked_step.dart) · [RSS sampler](../compiler/phase.py)

| Workload | MIR off | MIR on |
| --- | ---: | ---: |
| Complete executable | 1.503 / 165.367 / 0.062 | 1.515 / 165.031 / 0.078 |
| Known object | 0.675 / 168.516 / 0.070 | 0.682 / 168.031 / 0.070 |
| Variable object | 0.738 / 168.047 / 0.078 | 0.727 / 168.195 / 0.070 |

## Reproduce

Run from the repository root on macOS ARM64. Repeat with
`--no-simplify-mir` for unoptimized MIR. For the baseline, run the same
fixture through its compiler with `--experimental-ssa` to permit fallback.

```sh
dart run tool/build.dart
out=$(mktemp -d)
src=test/programs/classes/objects_keep_identity_across_calls.dart
build/dartc "$src" --target=macos-arm64 --require-ssa --report-backend -o "$out/main"
"$out/main"
"$out/main" alternate
for kind in known variable; do
  build/dartc "test/driver/object_calls/$kind.dart" --target=macos-arm64 \
    --experimental-ssa --kind=object --header "$out/exercise.h" -o "$out/$kind.o"
  clang -O2 -Wl,-dead_strip -I"$out" test/driver/object_calls/caller.c \
    "$out/$kind.o" -o "$out/$kind"
  "$out/$kind"
  size -m "$out/$kind.o" "$out/$kind"
  nm -u "$out/$kind.o"
  otool -tvV "$out/$kind.o"
  clang -O2 -I"$out" bench/native/object_calls.c "$out/$kind.o" -o "$out/hot"
  variable=0
  if [ "$kind" = variable ]; then variable=1; fi
  "$out/hot" 914791 "$variable"
done
```
