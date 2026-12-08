# Compiler workers

Compile the two exports in `test/driver/workers/exports.dart` and their two imported helpers to one macOS ARM64 object. The native test compiles its C caller once, links it against each object, and checks both results with runtime integers. The test requires all four Dart bodies from `pub/`. An optimized object is 448 B and an unoptimized object is 456 B with either worker count. [C host test](../../test/driver/compiler_workers_test.dart)

In the two-worker run, `dartc-worker-1` returned `shifted` and `choose`, and `dartc-worker-2` returned `chosen` and `twicePlus`. The Mach-O writer received `shifted, chosen, choose, twicePlus` in both modes and resolved their symbolic calls at layout. The two imports make the helpers' names available to the exporting library. [Dart imports](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20084-L20089)

Run from the workspace root on Apple Silicon with the Dart SDK directory as the argument.

```sh
dart test test/driver/compiler_workers_test.dart
python3 bench/compiler/measure_workers.py "$DART_SDK" --raw build/issue278/worker-samples.json
```

The SDK AOT-compiles the probe. Each trial resolves the ASTs in a fresh process. Timing starts at `ObjectPlan(units)` and ends with the Mach-O bytes in memory. It includes MIR construction and optimization, isolate startup and communication, native instruction encoding, and object assembly. The parent compares SHA-256 for every object of the same input size after timing. `--copies` replicates the two exports and two helpers under distinct names and keeps the original exports callable by the same C host.

Each round times 1, 2, 4, 8, the host CPU count, auto, and a second run with one worker (A/A). Settings rotate through every position in both directions over 14 rounds on this host. The driver estimates work from the original reachable MIR, allowing one automatic worker per 128 SSA value numbers up to the host's CPU count and the number of functions. In a separate sizing run, two workers broke even at 32 functions and first gained time at 64.

The parent samples RSS during generation with Darwin's `proc_pid_rusage`, polling at a requested 250 µs interval. It uses the kernel peak when the process sets a new high-water mark during generation. Otherwise the recorded peak is the largest observed RSS, including measurements at both ends. Peak RSS includes the resident ASTs and SDK runtime. Growth is relative to RSS immediately before `ObjectPlan`. The optional JSON retains individual timings, sample counts, memory readings, object digests and execution order.

## Results

Apple M3 Max (10 performance cores and 4 efficiency cores), macOS 27.2.1, Dart SDK 3.14.0 AOT, MIR optimization enabled. Each cell gives median compilation time and phase peak RSS from 14 rounds. The time change pairs auto with one worker in the same round.

| Reachable functions | 1 worker | 2 workers | 4 workers | 8 workers | 14 workers | Auto (actual workers) | Paired change | A/A variation |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 4 | 295 µs / 109.0 MiB | 343 µs / 109.1 MiB | 402 µs / 109.2 MiB | 404 µs / 109.1 MiB | 405 µs / 109.2 MiB | 305 µs / 109.0 MiB (1) | +1.6% | 5.7% |
| 64 | 749 µs / 109.0 MiB | 665 µs / 109.1 MiB | 683 µs / 109.0 MiB | 1.56 ms / 109.5 MiB | 1.82 ms / 109.7 MiB | 684 µs / 109.1 MiB (2) | −9.3% | 3.8% |
| 512 | 4.02 ms / 113.4 MiB | 3.25 ms / 112.8 MiB | 2.72 ms / 112.8 MiB | 2.53 ms / 112.9 MiB | 2.48 ms / 112.9 MiB | 2.51 ms / 112.8 MiB (14) | −38.5% | 1.2% |
| 4,096 | 42.71 ms / 134.2 MiB | 38.79 ms / 138.6 MiB | 38.33 ms / 136.7 MiB | 38.95 ms / 137.8 MiB | 41.38 ms / 139.0 MiB | 39.15 ms / 139.2 MiB (14) | −9.4% | 3.2% |
| 16,384 | 190.27 ms / 295.4 MiB | 164.68 ms / 295.1 MiB | 127.24 ms / 291.3 MiB | 143.54 ms / 285.7 MiB | 129.69 ms / 284.6 MiB | 134.10 ms / 284.7 MiB (14) | −30.5% | 6.9% |

The four-function fixture has at most four nonempty batches. Requesting 8 or 14 workers therefore started four. At 4,096 functions, four workers had the lowest median, and auto used 5.0 MiB more peak RSS than one worker. At 16,384 functions, auto reduced peak RSS by 10.7 MiB. Generation grew RSS by 46.9 MiB with one worker and 37.9 MiB with auto at that size. These larger inputs are synthetic replications of this fixture.

[Measure a compiled dartc building hello and itself](self_host/README.md) for whole-process time, peak RSS and a CPU profile.
