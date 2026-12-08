# Integer bindings at a C export

`integer_calls.dart` exports five C functions. Its caller evaluates eight pairs, including signed overflow, checks the persistent call count and reads two signed Int32 results. On macOS ARM64, `--experimental-ssa` builds the entire Dart library in `pub/`. Both the object and the static archive pass with MIR optimization on and off. [Dart source](../../test/driver/integer_calls.dart) · [C caller](../../test/driver/integer_calls.c) · [Ownership and byte checks](../../test/driver/integer_calls_test.dart)

| macOS ARM64 artifact | MIR on | MIR off |
| --- | ---: | ---: |
| Object on main before #283, explicit SSA | 116,792 B | 116,872 B |
| Object with isolate bindings, explicit SSA | 1,200 B | 1,248 B |
| Static archive with isolate bindings, explicit SSA | 1,480 B | 1,528 B |
| Default object, both revisions | 116,768 B | 116,768 B |
| Default static archive, both revisions | 117,048 B | 117,048 B |

The new object's machine code takes 352 / 396 B. Writable storage holds the 8-byte counter and a 64-byte recursive mutex. Mach-O headers, alignment, relocations and symbol information account for the remaining 776 / 780 B. Its two imports are `pthread_mutex_lock` and `pthread_mutex_unlock`. A Clang `-Oz` build of the five exports with the same locking contract takes 1,512 B, including 208 B of instructions. The older sequential C control measured 824 B, compared with the then-mixed Dart object's 111,968 B. The default objects, archives and public headers match main byte for byte. [C control](integer_calls.c) · [Historical measurements](https://github.com/medz/dartc/issues/283) · [Default-backend rollout](https://github.com/medz/dartc/issues/273)

## Native execution at the initial migration

Apple M3 Max, six interleaved rounds with a repeated baseline. Each timing calls the export 16,777,216 times from the same compiled C loop. `chain` feeds each result to the next call. `eight` maintains eight independent chains. All variants produce the same checksum for each workload. [Timed host](integer_steps.c)

| Optimized entry | Earlier chain → current | Earlier eight → current | Peak RSS, chain |
| --- | ---: | ---: | ---: |
| `integer_calls.observedStep`, main → current | 16.803 → 10.564 ns | 16.754 → 10.544 ns | 1.78 → 1.73 MiB |
| `integer_forwarding.observe`, draft → current | 12.184 → 2.775 ns | 12.198 → 2.910 ns | 1.75 → 1.75 MiB |

The locked C control took 8.430 ns per chained `observedStep`. Baseline repeat variation was 0.27% for `observedStep` and 0.53% for `observe`. The stateless `integer_calls.step` changed by −0.94% against 3.62% repeat variation. The draft put a lock around `integer_forwarding` because of its recursive helper. The MIR proof removes that lock, restoring main's 520 / 600 B objects byte for byte. A recursive path that can repeat with equal arguments keeps admission. [Recursive source](../../test/driver/integer_forwarding.dart) · [Termination controls](../../test/driver/integer_object_contract_test.dart)

Linking the same C caller shrank the complete executable from 117,368 B to 50,408 B. The C control linked to 50,440 B. Starting the caller and running all eight pairs took 2.09 ms on both Dart revisions across 24 optimized trials. The paired change (−2.2%) was within baseline repeat variation (4.5%).

## Compiler cost at the initial migration

For `integer_calls`, the `pub/` phase starts with the program and SDK ASTs resolved and ends with the serialized object in memory. Every sample matched the normal CLI byte for byte. Six interleaved rounds with a repeated draft baseline gave these medians. [Phase probe](../compiler/linked_step.dart) · [RSS sampler](../compiler/phase.py)

| MIR optimization | Generation time | Peak RSS | Growth over phase entry | Paired time change vs. draft | Draft repeat variation |
| --- | ---: | ---: | ---: | ---: | ---: |
| On | 671 µs | 171.7 MiB | 80 KiB | +0.4% | 17.4% |
| Off | 654 µs | 172.4 MiB | 64 KiB | −2.8% | 8.9% |

Both time changes fall inside the observed repeat variation. The complete compiler built by `tool/build.dart` grew from 15,563,862 B to 15,678,774 B. A single self-build took 49.7 s on main and 56.9 s before the initializer-proof changes below.

## Root selection and initializer summaries

The current path selects integer bindings from the original MIR of a closed
artifact. It propagates definite assignments through direct calls, and it
reports an unsupported initializer only when the selected code can reach its
unbound arm. A mixed artifact does not share its binding layout with `pub/`.
[C callers and ownership](../../test/driver/integer_calls_test.dart) ·
[Initializer cases](../../test/driver/integer_initializer_test.dart) ·
[Explicit roots](../../test/driver/integer_object_contract_test.dart)

The 30-level helper regression gives each path a different integer argument
and uses the computed result to choose a branch. A concrete evaluator would
visit over one billion distinct leaf calls. The driver instead composes one
summary per acyclic callee; only the proved short reentrant path is followed.
The regression compiles a 3,400 B object. The huge native workload is not run.
A separate small C caller checks a three-reentry getter on the minimum macOS
pthread stack; an unproved or deeper path is refused at the initializer.

On the same Apple Silicon host, four interleaved baseline, candidate, baseline
repeat and 30-level samples measured from resolved ASTs to the complete object.
Each sample matched its CLI artifact byte for byte. At 14 levels the old and
new objects also match (2,248 B in each mode). The older evaluator was not run
at 30 levels. These are compile times, not native run times.

| MIR | 14 levels, old / repeat | 14 levels, new | 30 levels, new | 14 levels, peak RSS old → new |
| --- | ---: | ---: | ---: | ---: |
| On | 289.09 / 296.84 ms | 1.57 ms | 1.50 ms | 192.78 → 171.63 MiB |
| Off | 290.02 / 289.58 ms | 2.55 ms | 1.36 ms | 192.51 → 169.40 MiB |

Compared with `d63a8356`, both `integer_calls` objects, archives, C headers,
complete linked executables and their output match byte for byte. The
`integer_bindings` control grows from 2,248 to 2,272 B: 8 B of text and two
8 B relocations, with the same 136 B of writable data and the same native
output. Single `tool/build.dart` runs took 57.9 and 57.4 seconds and produced
15,695,190 B each. One run per revision does not establish a self-build speed
change.

## Review follow-up

The binding analysis summarizes callees before callers and tracks assignment
facts for getters that selected bodies can call. Objects from caller-first
chains of 256 and 512 helpers still match `5ac69965` byte for byte at 24,344 B
and 47,896 B. The feasible-branch fixture now passes in both MIR modes. Its
object grows from 1,008 to 1,056 B because the fixture adds an input-dependent
join and arithmetic, increasing text by 44 B and alignment by 4 B. Writable
data stays at 80 B and the linked C caller stays at 50,072 B.

A cyclic initializer that calls a long acyclic chain of distinct binding
writes is refused at its source position before composing the over-limit
callee's writes. On macOS ARM64 with MIR simplification off, two interleaved
whole-CLI runs of a 1,024-helper chain took 3.74–3.92 s and 427.0–427.6 MiB RSS
at `5ac69965`, and 3.02–3.16 s and 417.9–421.9 MiB with the lazy summaries.
The 8,192-helper version reported the same diagnostic in 4.66 s at 485.0 MiB.
The 25-helper version still returns 7 to C in both modes. Its 2,880 B object
and 50,072 B linked caller match the baseline in the optimized run.

For a guarded C export with 32,768 non-inlined calls, the checked path catches
`StackOverflowError` on a 256 KiB macOS pthread stack and returns −1. The native
test also checks that a shallow guarded body remains eligible below a checked
caller. The C signature test keeps the invalid `void` export body available to
Dart callers and removes its public alias, reducing the test object from 448
to 424 B with the same 84 B of text.

For a balanced dispatcher of shallow forwarders, each forwarder calls the
same balanced writer. Both levels share summary effects, and proof state
contains only bindings the initializer can read. With 1,024 forwarders and
4,096 setter-only integer bindings, a macOS ARM64 whole-CLI run went from
15.23 s and 1,012 MiB peak RSS at `eb84f9fd` to 3.73 s and 511 MiB. The
586,736 B object matches byte for byte with MIR simplification off.

With 4,096 forwarders and 8,192 bindings, the new CLI emitted a 1,360,872 B
object in 5.38 s at 687 MiB peak RSS. Its 131,160 B data section holds every
binding word along with the initializer and C admission state. The linked
C caller observes 7 on both reads. A smaller control reads all 2,048 written
words inside the proof and still emits the same 416,704 B object as the
baseline. The 1,648 B native regression also reads a setter-only binding
after initialization and checks that two successive swaps use their incoming
values, in both MIR modes.

Both `tool/build.dart` outputs are 15,711,606 B. The `eb84f9fd` build took
231.6 s alongside the full test suite. The standalone follow-up took 50.8 s.

## Reproduce on Apple Silicon

Run from the workspace root with Dart SDK 3.14. The phase probe checks every byte against the supplied CLI object before returning a sample. It is for a `pub/`-owned object, not the separately owned parts of a mixed object. To repeat a build without MIR optimization, add `--no-simplify-mir` to the object and archive commands and change the probe mode to `off`.

```sh
dart pub get
dart run patchwork apply analyzer
dart run tool/build.dart
out=build/integer-bindings
mkdir -p "$out"
build/dartc test/driver/integer_calls.dart --target=macos-arm64 --experimental-ssa --kind=object --header "$out/integer_calls.h" -o "$out/integer_calls.o"
build/dartc test/driver/integer_calls.dart --target=macos-arm64 --experimental-ssa --kind=static -o "$out/integer_calls.a"
clang -Oz -I"$out" -c bench/native/integer_calls.c -o "$out/control.o"
clang -Oz -I"$out" -c test/driver/integer_calls.c -o "$out/host.o"
clang -O2 -I"$out" -DENTRY=observedStep '-DENTRY_HEADER="integer_calls.h"' -c bench/native/integer_steps.c -o "$out/loop.o"
for library in "$out/integer_calls.o" "$out/integer_calls.a" "$out/control.o"; do
  clang "$out/host.o" "$library" -o "$out/caller"
  "$out/caller" 3 4 -6 2 -2 2 0 0 9223372036854775807 0 -9223372036854775808 0 9223372036854775807 1 -9223372036854775808 -1
  clang "$out/loop.o" "$library" -o "$out/loop"
  "$out/loop" chain
  "$out/loop" eight
done
dart compile exe bench/compiler/linked_step.dart -o "$out/phase"
PYTHONPATH=bench/compiler python3 -c 'from phase import sample_phase; print(sample_phase(["build/integer-bindings/phase", "--object", "build/integer-bindings/integer_calls.o", "test/driver/integer_calls.dart", "on", "build/integer-bindings/phase.o"]))'
dart test test/driver/integer_calls_test.dart test/driver/isolate_bindings_test.dart test/driver/integer_object_contract_test.dart test/driver/integer_initializer_test.dart
```
