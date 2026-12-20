# When the worker helps

[Serial and enabled runs][report-schedule.csv] · [Thread observations][report-probes.csv] ·
[Call sizes][report-threshold.csv] · [C and assembly](results.md)

The omitted policy and `--parallel=0` gave byte-identical programs.
Compare those with `--parallel=auto` and `--parallel=1,none`.
Automatic scheduling can change its decision with host load. The probe
runs separately so the measurements include startup, work submission,
synchronization and join without the observer.

## Overlap and serial order

[loops.dart][test-parallel-loops.dart] applies two recurrences
with seeds 37 and 53. On `24000000 24000001` it printed `1954913424`.
With `then` between the arguments the first recurrence needs the result
of the second and the answer is `1910840427`. For automatic scheduling
the table gives median wall time in ms, including launch, and an overlap
lower bound in ms. For these single-helper observations the bound is the
positive part of caller CPU plus worker CPU minus elapsed time through
join. The last column covers [foreign.dart][test-parallel-foreign.dart]
with a native owner-thread check and no forced CPU count.

| Host | Serial | Auto | Change | Loop overlap | Foreign overlap |
| --- | ---: | ---: | ---: | ---: | ---: |
| macos-arm64 | 57.073 | 32.845 | −42.45% | 28.662 | 27.575 |
| linux-arm64 | 43.596 | 22.938 | −47.39% | 21.902 | 21.379 |
| linux-x64 | 4.384 | 2.616 | −40.34% | 1.883 | 1.893 |

The chained control and the ordered foreign call had no joins.
The foreign result was `1954913437` in both orders.
[Effects][test-parallel-serial.dart] checked argument order,
global state, calls through a function value and objects crossing calls.
[Throws][test-parallel-throws.dart] printed `17` or `7`.
Both programs and the tiny pair stayed serial. Forced thread creation
failure returned the original `1954913424` with zero joins on all six
enabled runs. The `CPUs` and `create` columns distinguish simulated
availability and failure from unforced observations.

The native controls combine [one caller][loops.c] and
[variable-trip kernels][bench-native-history]. The `loops-two` and `loops-chain`
rows cover whole launches and marked work. Even without a join, the
Linux ARM64 chained launch took 2.77% longer in automatic mode and
2.79% longer with the fixed limit. Neither loss is hidden by the faster
independent pair.

## Startup and the worker budget

The [native policy test][test-parallel_test.dart-l163-l181]
checks that the default pair omits `pthread_create` and runs serially.
It compares the complete files for an omitted flag and `--parallel=0`,
and for `--parallel` and `--parallel=auto`. The [separate measurements][report-schedule.csv]
also compare an explicit one-worker limit. Each pair below is **serial /
enabled** in its own rotation. Peak RSS covers the full process.
The tiny input includes launch and two small calls without a worker.
All six tiny comparisons were inconclusive. The independent input
used the two long loops above, with all six gains outside the noise band.

| Host | Input | Policy | Elapsed ms | Peak MiB | File B |
| --- | --- | --- | ---: | ---: | ---: |
| macos-arm64 | Tiny | `auto` | 3.233 / 2.835 | 1.25 / 1.27 | 33110 / 33478 |
| macos-arm64 | Tiny | `1,none` | 2.535 / 2.650 | 1.25 / 1.25 | 33110 / 33430 |
| macos-arm64 | Independent | `auto` | 57.073 / 32.845 | 1.25 / 1.28 | 33127 / 33479 |
| macos-arm64 | Independent | `1,none` | 58.522 / 32.973 | 1.25 / 1.28 | 33127 / 33447 |
| linux-arm64 | Tiny | `auto` | 0.599 / 0.673 | 0.86 / 0.98 | 3264 / 7256 |
| linux-arm64 | Tiny | `1,none` | 0.605 / 0.687 | 0.86 / 0.98 | 3264 / 6448 |
| linux-arm64 | Independent | `auto` | 43.596 / 22.938 | 0.86 / 1.36 | 3696 / 7704 |
| linux-arm64 | Independent | `1,none` | 43.567 / 22.880 | 0.86 / 1.36 | 3696 / 6880 |
| linux-x64 | Tiny | `auto` | 0.472 / 0.519 | 1.22 / 1.66 | 3136 / 7096 |
| linux-x64 | Tiny | `1,none` | 0.468 / 0.521 | 1.22 / 1.66 | 3136 / 6256 |
| linux-x64 | Independent | `auto` | 4.384 / 2.616 | 1.22 / 2.20 | 3616 / 7608 |
| linux-x64 | Independent | `1,none` | 4.416 / 2.612 | 1.22 / 2.16 | 3616 / 6784 |

## Size sweep

[Pair][test-parallel-pair.dart] gets `2 + n / 25000` copies of
`x` for the repeated cases. It sums squares through `n` and `n+1`
160 times. The marked variant repeats 1,600 times. The two-input,
one-input and empty cases select a tiny pair, 60 million versus 101
terms, and 60 million versus 60,000,001 terms. For the repeated version
the linked file sizes were as follows.

| Host | Serial B | Auto B | Fixed B |
| --- | ---: | ---: | ---: |
| macos-arm64 | 33110 | 33478 | 33430 |
| linux-arm64 | 3264 | 7256 | 6448 |
| linux-x64 | 3136 | 7096 | 6256 |

The 33-round Xeon 6975P-C run lost 13.28% with auto at 100,000 terms
and gained 29.73% at 250,000. The fixed policy lost 17.03% and
10.29% at 100,000 and 200,000. On an EPYC 9V74 with the same dartc
image the 100,000 auto median improved by 47.76% despite zero observed
joins. Keep the CPU and executable layout with each timing. A faster
median does not establish parallel work.

For the native comparisons the [C loop][squares.c] compiled
to a closed form. The [ARM][squares.arm64.s] and
[x64][squares.x64.s] kernels independently divide the
factors of `n(n+1)(2n+1)` by 2 and 3. The [caller][pair.c]
retains the helper across repeated requests. The Dart image still
performed per-term arithmetic. This difference was visible even in the
serial case. For 250,000 terms repeated 1,600 times the Linux ARM64
hot medians were 383.925 ms in Dart, 9.536 µs in C and 21.985 µs in
assembly. The [arithmetic proof](methods.md#ownership-and-proof-boundaries)
checks the required 64-bit results including wrap.

On M1 the 160-pair automatic probes for 250,000 and 300,000 terms had
zero joins while C and assembly had one. The [budget repeat][budget.dart]
measured both possibilities and probed each arm before and after.
Dart stayed serial. With zero helpers on all sides it took 46.421 and
55.848 ms against C at 2.545 and 2.480 ms and assembly at 2.340 and
2.509 ms. The original two comparisons and the two one-worker controls
in the repeat are marked `unmatched` in [native.csv][report-native.csv]. They
are excluded from the counts. The probe brackets a timing interval.
It cannot witness each uninstrumented launch.

## Mixed boundary and strict control

[The two-worker-input sweep][bench-native-mixed_calls.md] varied the first call
from 0 to 24 million terms, the second with one extra term or one
eighth as many. The mixed run required `together` and `mix` and checked
the import of `observe`. The separate strict source removed the
one-iteration `do` block. The following are automatic changes relative
to serial for the strict source, over 16 rotations with A/A.
An asterisk marks an inconclusive difference.

| First / second | macos-arm64 | linux-arm64 | linux-x64 |
| --- | ---: | ---: | ---: |
| 524288 / 524289 | +15.30%* | +33.58% | +29.16% |
| 2097152 / 2097153 | +4.75%* | +10.73% | +5.59%* |
| 8388608 / 8388609 | +13.39%* | −18.13% | −25.27% |
| 24000000 / 24000001 | −16.47%* | −35.26% | −39.50% |
| 24000000 / 3000000 | −1.04%* | +1.13%* | −1.60%* |

At 524,288 every strict automatic probe joined a helper but none
established overlap. At 2,097,152 all three established overlap.
The first clear strict automatic improvement in this sweep was at
8,388,608 on both Linux hosts. The Mac sweep gives no such threshold.
Neither overlap nor an imbalanced pair alone proves a wall-time gain.

[report-schedule.csv]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/report/schedule.csv
[report-probes.csv]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/report/probes.csv
[report-threshold.csv]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/report/threshold.csv
[test-parallel-loops.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/test/parallel/loops.dart
[test-parallel-foreign.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/test/parallel/foreign.dart
[test-parallel-serial.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/test/parallel/serial.dart
[test-parallel-throws.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/test/parallel/throws.dart
[loops.c]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/loops.c
[bench-native-history]: https://github.com/medz/dartc/tree/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/native/history
[test-parallel_test.dart-l163-l181]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/test/parallel_test.dart#L163-L181
[test-parallel-pair.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/test/parallel/pair.dart
[squares.c]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/squares.c
[squares.arm64.s]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/squares.arm64.S
[squares.x64.s]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/squares.x64.S
[pair.c]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/pair.c
[budget.dart]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/budget.dart
[report-native.csv]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/report/native.csv
[bench-native-mixed_calls.md]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/native/mixed_calls.md
