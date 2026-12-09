# Closures and tear-offs on macOS ARM64

The complete Dart program calls a counter after its creator returns. An alias
observes the first mutation and a second counter has independent storage.
A second program mutates a captured parameter from its owner and two
different literals before returning one through a final local. Both programs
run with strict SSA and agree with Dart in both MIR modes.
[Counter and tear-offs](../../test/programs/closures/closures_keep_their_context.dart) · [Shared capture](../../test/programs/closures/closures_share_captured_parameters.dart) · [Native execution and ownership](../../test/driver/closure_calls_test.dart)

Lexical lookup identifies the captured binding. A call establishes a new
binding for each formal parameter. Multiple evaluations of a function literal
have implementation freedom over function identity. Extracting the same
method from the same receiver yields equal functions. A non-generic alias
for a non-generic class names the same constant constructor tear-off as the
class. The program checks receiver identity, a different method, and
`identical(Gauge.new, Meter.new)`.
[Scopes](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L1075-L1102) · [Calls](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12702-L12710) · [Function literals](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13644-L13660) · [Method equality](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15315-L15332) · [Constructor aliases](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.15/constructor-tearoffs/feature-specification.md#L142-L145)

A command-line argument changes which of two extracted methods is passed to
the same Dart helper. The two methods have different default arguments.
Interleaving a named and positional argument and then calling
`Function.apply` records the trace `1234`. An unknown name records the fifth
side effect before the shape error. The program also catches a bad value
type and an integer thrown by the target through its caller. The second
program exercises null positional arguments and a missing required name.
[Argument evaluation order](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.17/named-arguments-anywhere/feature-specification.md#L130-L139) · [Binding and type checks](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13328-L13367) · [Exception handling](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19226-L19246) · [Public Function.apply contract](../../src/sdk/std/lib/core/function.dart#L106-L147)

## Representation and native output

Measurements used Dart 3.14.0, macOS 27.2.1 ARM64 and Apple Clang 21.
The baseline is `64e4c04ecc8b17b6b7739fa61b76905e00e22295` on the same
source and options. Its normal CLI used legacy for the complete program and
reported a positioned refusal under `--require-ssa`. The candidate produced
the same signed bytes with and without that requirement. Each cell gives
whole-file bytes / executable text bytes. The baseline produced identical
sizes in both MIR modes.

| Artifact | Baseline | SSA, MIR off | SSA, MIR on |
| --- | ---: | ---: | ---: |
| Complete executable | 197437 / 123608 | 33165 / 2256 | 33165 / 1764 |
| Immediate, C object | 115160 / 53008 | 408 / 64 | 360 / 12 |
| Escaping, C object | 115160 / 53008 | 432 / 84 | 432 / 84 |
| Selected, C object | 117952 / 53540 | 624 / 276 | 552 / 208 |
| Immediate, linked caller | 117064 / 53088 | 33464 / 144 | 33464 / 92 |
| Escaping, linked caller | 117064 / 53088 | 33464 / 164 | 33464 / 164 |
| Selected, linked caller | 117064 / 53620 | 33464 / 356 | 33464 / 288 |

Each object exports `exercise(int64_t seed, int64_t by)` to an independently
linked C host. With MIR off the immediate call reserves an aligned frame,
writes the integer to an 8-byte cell and directly calls the literal. With
MIR on, the single-block cell has no observed address. Replacing each read
with its last write leaves a tail branch to `add x0, x0, x1` followed by `ret`.
[Immediate caller](../../test/driver/closure_calls/immediate.dart)

The escaping case keeps one 8-byte cell in the C export's native frame.
A direct call gives its address to the factory, which initializes the cell
and returns its address. A second direct call reads, adds and writes the cell.
The closure runs after the factory frame has gone. Across this Dart library
boundary both MIR modes retain 21 instructions, including the export
prologue and epilogue. Both cases have zero heap allocations, function descriptors,
lookup tables and undefined symbols.
[Escaping caller](../../test/driver/closure_calls/escaping.dart)

The selected case evaluates the choice once. Its two-word descriptor holds
the target tag and receiver pointer. Each arm has a distinct frame slot and
only the taken arm initializes it. The imported helper loads the tag, compares
it and branches to the chosen implementation. MIR on inlines both method
bodies. A closed set of targets allows direct branches and direct calls with
one specialization per argument representation. A general function pointer
would also need a calling convention for its context and argument shape.
The frontend admits a returned literal when it can prove the caller owns
its capture storage. Other lifetimes and argument collections can still use
the existing compiler.
[Selected caller](../../test/driver/closure_calls/selected.dart)

The three SSA objects contain only text. The legacy immediate and escaping
objects were byte-identical. Their Dart body already reduced to two loads, an
add, a store and a return inside the legacy host entry. Each retained 11260 bytes of read-only
constants, 10888 bytes of data constants, 6584 bytes of data and twelve
imports. In the complete program, read-only constants shrink from 27316 to
29 bytes and zero-fill storage from 6616 to 8 bytes for the trace. All 30654
bytes of data constants disappear. Six libSystem imports implement console
output and error handling.

## Execution and compiler cost

The C host checks its sum outside the timed interval. Seven shuffled triplets
per seed compare baseline, repeat-baseline and candidate after warmup. Each
run makes 1048576 calls on 256 pseudorandom pairs. Both signs reach the
selected method in the same binary. Seed 914791 was held out. The
existing known-receiver program is a control for ordinary object dispatch.
Its object was byte-identical across revisions in both modes.
[Benchmark caller](object_calls.c) · [Known-receiver control](../../test/driver/object_calls/known.dart)

| Call, MIR on | Seed | Baseline ns/call | Repeat | SSA | SSA min–max |
| --- | ---: | ---: | ---: | ---: | ---: |
| Immediate | 17 | 15.921 | 15.870 | 0.992 | 0.989–1.176 |
| Immediate | 914791 | 15.911 | 15.946 | 0.992 | 0.989–1.081 |
| Escaping | 17 | 15.898 | 15.902 | 1.856 | 1.738–1.922 |
| Escaping | 914791 | 15.899 | 15.900 | 1.736 | 1.732–1.869 |
| Selected | 17 | 23.697 | 23.740 | 3.401 | 3.149–6.501 |
| Selected | 914791 | 23.449 | 23.308 | 3.199 | 2.884–3.336 |
| Known receiver | 17 | 2.279 | 2.251 | 2.211 | 2.074–3.698 |
| Known receiver | 914791 | 1.988 | 1.976 | 1.983 | 1.976–2.137 |

Median peak RSS on the held-out seed was 1.797 / 1.750 MiB for immediate,
1.797 / 1.766 MiB for escaping and 6.344 / 1.766 MiB for selected
(baseline / candidate). The control used 1.766 MiB in both versions. Its
timing difference is within repeat variation. A one-second `sample` of the
selected caller on that seed found mutex acquisition, release and stack
discovery in the baseline. In the candidate, 597 leaf samples fell in the
generated `exercise` range. Profiling used 2^27 and 2^29 calls, respectively.

Compiling the complete program with the ordinary CLI took median
920.6 / 910.4 / 412.7 ms and peak RSS 221.47 / 221.44 / 175.66 MiB
(baseline / repeat / candidate, seven triplets). Launching it with one argument
took 2.218 / 2.094 / 2.009 ms and 1.922 / 1.922 / 1.594 MiB across eleven
triplets. The process-launch timings include OS startup and console output.
One `tool/build.dart` build of the compiler itself took 52.9 s and produced
15892182 bytes at baseline. The candidate took 53.0 s and produced
15990678 bytes, an increase of 98496 bytes.

Six fresh processes per cell resolved the input and SDK ASTs before measuring
generation through the complete signed executable or object. Each output
matched the normal CLI byte for byte. The table gives median milliseconds /
phase peak RSS in MiB / growth from phase entry in MiB. The baseline needed
legacy to produce these artifacts.
[Generation probe](../compiler/linked_step.dart) · [RSS sampler](../compiler/phase.py)

| Workload | MIR off | MIR on |
| --- | ---: | ---: |
| Complete executable | 1.836 / 167.320 / 0.094 | 1.849 / 167.859 / 0.094 |
| Immediate object | 0.606 / 175.500 / 0.070 | 0.587 / 172.172 / 0.078 |
| Escaping object | 0.627 / 171.234 / 0.078 | 0.696 / 175.008 / 0.070 |
| Selected object | 0.929 / 174.062 / 0.078 | 0.857 / 171.008 / 0.078 |

## Reproduce

Run from the repository root on macOS ARM64. Add `--no-simplify-mir` for
unoptimized MIR. Use the same source with the baseline compiler and
`--experimental-ssa` to allow its fallback.

```sh
dart run tool/build.dart
out=$(mktemp -d)
src=test/programs/closures/closures_keep_their_context.dart
build/dartc "$src" --target=macos-arm64 --require-ssa --report-backend -o "$out/main"
"$out/main"
"$out/main" alternate
for kind in immediate escaping selected; do
  build/dartc "test/driver/closure_calls/$kind.dart" --target=macos-arm64 \
    --experimental-ssa --kind=object --header "$out/exercise.h" -o "$out/$kind.o"
  clang -O2 -Wl,-dead_strip -I"$out" test/driver/closure_calls/caller.c \
    "$out/$kind.o" -o "$out/$kind"
  "$out/$kind"
  size -m "$out/$kind.o" "$out/$kind"
  nm -u "$out/$kind.o"
  otool -tvV "$out/$kind.o"
  clang -O2 -Wl,-dead_strip -I"$out" bench/native/object_calls.c "$out/$kind.o" -o "$out/hot"
  workload=2
  if [ "$kind" = selected ]; then workload=3; fi
  "$out/hot" 914791 "$workload"
done
```
