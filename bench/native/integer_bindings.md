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

## Native execution

Apple M3 Max, six interleaved rounds with a repeated baseline. Each timing calls the export 16,777,216 times from the same compiled C loop. `chain` feeds each result to the next call. `eight` maintains eight independent chains. All variants produce the same checksum for each workload. [Timed host](integer_steps.c)

| Optimized entry | Earlier chain → current | Earlier eight → current | Peak RSS, chain |
| --- | ---: | ---: | ---: |
| `integer_calls.observedStep`, main → current | 16.803 → 10.564 ns | 16.754 → 10.544 ns | 1.78 → 1.73 MiB |
| `integer_forwarding.observe`, draft → current | 12.184 → 2.775 ns | 12.198 → 2.910 ns | 1.75 → 1.75 MiB |

The locked C control took 8.430 ns per chained `observedStep`. Baseline repeat variation was 0.27% for `observedStep` and 0.53% for `observe`. The stateless `integer_calls.step` changed by −0.94% against 3.62% repeat variation. The draft put a lock around `integer_forwarding` because of its recursive helper. The MIR proof removes that lock, restoring main's 520 / 600 B objects byte for byte. A recursive path that can repeat with equal arguments keeps admission. [Recursive source](../../test/driver/integer_forwarding.dart) · [Termination controls](../../test/driver/integer_object_contract_test.dart)

Linking the same C caller shrank the complete executable from 117,368 B to 50,408 B. The C control linked to 50,440 B. Starting the caller and running all eight pairs took 2.09 ms on both Dart revisions across 24 optimized trials. The paired change (−2.2%) was within baseline repeat variation (4.5%).

## Compiler cost

For `integer_calls`, the `pub/` phase starts with the program and SDK ASTs resolved and ends with the serialized object in memory. Every sample matched the normal CLI byte for byte. Six interleaved rounds with a repeated draft baseline gave these medians. [Phase probe](../compiler/linked_step.dart) · [RSS sampler](../compiler/phase.py)

| MIR optimization | Generation time | Peak RSS | Growth over phase entry | Paired time change vs. draft | Draft repeat variation |
| --- | ---: | ---: | ---: | ---: | ---: |
| On | 671 µs | 171.7 MiB | 80 KiB | +0.4% | 17.4% |
| Off | 654 µs | 172.4 MiB | 64 KiB | −2.8% | 8.9% |

Both time changes fall inside the observed repeat variation. The complete compiler built by `tool/build.dart` grew from 15,563,862 B to 15,678,774 B. A single self-build took 49.7 s on main and 56.9 s before the initializer-proof changes below.

## Initializer proof

Compared with `b914ffcb`, direct helper writes and writes inside a mixed closure
now bypass a throwing initializer; the increasing, decreasing and signed-wrap
counters also compile. Both MIR modes produce 1,008 B for the pure helper
fixture, 115,504 B for the mixed closure, and 1,824 B for the pure counters.
The linked C callers check the bound values. The `integer_calls` CLI objects,
50,408 B linked callers and their output match the baseline byte for byte.
[Sources and ownership contracts](../../test/driver/integer_initializer_test.dart)

For the repeated-call fixture, use 14 levels of `fN() => fPrev() + fPrev()`
inside `again`, with the state-changing `put()` calls in the test. Four
interleaved A/B/A rounds measured resolved ASTs through complete object bytes;
the normal CLI and phase artifacts matched (1,856 B in both modes). These are
compiler measurements, not timings of the emitted functions.

| MIR | Baseline / repeat | With cache | Phase peak RSS, before → after | Growth over entry |
| --- | ---: | ---: | ---: | ---: |
| On | 67.37 / 66.63 ms | 1.17 ms | 175.13 → 172.52 MiB | 6.49 → 0.06 MiB |
| Off | 65.80 / 65.61 ms | 1.08 ms | 175.76 → 168.96 MiB | 4.55 → 0.07 MiB |

The 30-level regression compiles to 2,624 B in both modes; its two billion
native calls are not executed. A single `tool/build.dart` run per revision took
52.7 → 53.4 s and produced 15,678,774 → 15,695,190 B (+16,416 B). The time
difference alone is not evidence of a self-build speed change.

### Stack-bounded initializer proof

Compared with `01a6f4c2`, the earlier declarator in `int a = (value = 7) + 1,
b = value;` now binds the read. Its pure object is 856 B and its C caller gets
15. The 30-level sign-partition helper with three reentries is 3,104 B in both
MIR modes; a C caller gets 10 on a minimum-size macOS pthread. With a limit of
`1 << 30` the compiler instead refuses at the initializer. The former compiler
also accepted the billion-deep non-tail counter; its object was not run.

A smaller matched control uses nine sign helpers (`f8(n - 256)`) and the same
three reentries. Four interleaved A/B/A rounds measured resolved ASTs through
completed object bytes. The CLI and phase objects match, and both revisions'
1,608 B objects and linked C callers are byte-identical and return 10.

| MIR | Baseline / repeat | Stack-bounded | Phase peak RSS, before → after | Growth over entry |
| --- | ---: | ---: | ---: | ---: |
| On | 30.00 / 29.97 ms | 1.10 ms | 175.62 → 173.97 MiB | 6.56 → 0.09 MiB |
| Off | 30.19 / 29.81 ms | 1.28 ms | 176.72 → 173.04 MiB | 4.09 → 0.09 MiB |

`integer_calls` still produces the same 1,200 / 1,248 B objects, 50,408 B
linked callers and output in the two modes. `tool/build.dart` took 53.4 →
57.9 s and produced 15,695,190 B in both revisions. The single builds are
size observations, not a self-build speed comparison.

## Reproduce on Apple Silicon

Run from the workspace root with Dart SDK 3.14. The phase probe checks every byte against the supplied CLI object before returning a sample. For example, it rejects the 928 B of owned code in the mixed 117,152 B `integer_catches` object. To repeat a build without MIR optimization, add `--no-simplify-mir` to the object and archive commands and change the probe mode to `off`.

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
