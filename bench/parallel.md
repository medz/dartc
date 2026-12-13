# Native parallelism

[Issue #392](https://github.com/medz/dartc/issues/392) covers all 17 packages
under `pub/` at [the starting revision](https://github.com/medz/dartc/tree/fcc45c4cd1f641095023b3b18f56bfc54e7e652c/pub).
The targets are macOS ARM64, Linux ARM64 and Linux x64.

The automatic policy is opt-in. On the 14-core M3 Max, 14 independent
hashes took 460.44 ms on the caller and 51.93 ms with native scheduling.
The latter used 0.42 MiB more peak RSS. A compiler self-build had
essentially the same median time and used 25.98% less peak RSS after
releasing analysis state earlier. Short inputs and overlapping transfers
show why the workload matters.

[Three targets](#native-measurements) · [Compiler costs](#compiler-costs) ·
[Scaling by helper count](#helper-count-and-cpu-cost) ·
[Package coverage](#selection-and-coverage) · [Research](#design-references)

## Reproduction

```sh
dart test --tags native
dart run tool/formal.dart
dart run bench/parallel.dart build/dartc
```

The [manual CI run](../.github/workflows/ci.yml) with the `parallel` input
also supplies the embedded compiler entry written by [the build](../tool/build.dart)
and the previous compiler. Each host builds both revisions with the same
verified seed. The older compiler uses its two-worker dispatcher on that
entry. The current compiler builds a serial compiler, which builds one
with native scheduling. Both then compile the same entry with the same
options. The harness compares the latter outputs byte for byte and repeats
the build under a probe restricted to the generated worker entry. Timing
runs use no probe. The baseline compiler can emit different code.
Set `parallel_base` to a revision with `--parallel` to compare its
automatic scheduler against the current one on each pair size and run
both native compilers on the same entry with `--parallel`. Verify each
compiler's repeated output against its own first build.

For a repeated comparison with the old dispatcher, set the manual
workflow's `parallel_rounds` to `6`, or supply the round count locally.
Use the entry reported by this build. The checkout can retain entries
from other SDKs and different packers.

```sh
build/dartc-build --checkout="$PWD" --with="$seed" | tee build/compiler.log
entry="$(sed -n 's/^Compiler entry //p' build/compiler.log)"
test -f "$entry"
dart run bench/parallel.dart build/dartc "$entry" build/dartc-before 6
```

The default is one round. Alternating runs change which compiler goes
first. Outside the timed interval, every output is compared with its
own revision's reference. Ordinary pushes and pull requests do not run
these timing jobs.

[The program comparison](parallel.dart) alternates 11 launches of each
binary with a second copy of the serial binary as a control after warmup.
It checks every result. Time includes process startup, scheduling, teardown
and output. Peak RSS includes the whole process. See [the comparison
rule](compare.dart) for the spread and verdict. The first repeat size
that demonstrates a gain bounds the crossover for that workload and host.

[The probe](../test/parallel/observe.c) measures CPU on the caller and each
created thread separately. For one batch, the first creation through the
last join contains every worker interval. Divide excess CPU time over that
wall interval by the number of helpers for a lower bound on overlap.
Linux also runs a fixed pair with `taskset` on a single allowed CPU.

## How much work to schedule

There are two decisions. The compiler first checks which operations can
overlap safely. Then the generated program estimates how much parallel
work is worth starting. Changes to an estimate cannot make an unsafe call
eligible. All counts below exclude the caller unless stated otherwise.

1. Each independent call worth at least one grain contributes one place.
   A divisible sum or transfer contributes its number of full grains. The
   caller takes the first place. With no place left, the runtime skips CPU
   queries and thread creation. Statically short groups omit the service.
2. Let `P` be online CPUs and `A` the number allowed by affinity on Linux,
   or `P` on macOS. The sampled budget is
   `floor(A × P / max(P, floor(load) + 1))`. One idle CPU can time-share
   a helper. Under load the budget can fall to zero. This estimates
   contention from the host's one-minute load. Affinity does not measure
   [container CPU time quotas](https://go.dev/blog/container-aware-gomaxprocs).
   A process samples capacity at most once per second while in use, as
   [Go does](https://pkg.go.dev/runtime#GOMAXPROCS). On Linux the [load
   average](https://codebrowser.dev/linux/linux/include/linux/sched/loadavg.h.html#20)
   changes about every five seconds and even an [online CPU count](https://codebrowser.dev/glibc/glibc/sysdeps/unix/sysv/linux/getsysstats.c.html#220)
   can require opening a file. Demand still changes every batch.
3. Aim for the minimum of remaining work, the configured ceiling and
   `max(resident, budget)`. A fixed team skips load and clock queries.
   On an adaptive expansion a start that takes over 250 µs stops further
   growth for the batch once the requested floor is met. A failed start
   leaves all unclaimed work available to the caller.
4. An available thread can claim another slice. Most work runs outside
   the lock. Up to four slices per participant per range limit the cost
   of locking. The common cursor covers independent flat groups without
   a per-worker deque or background polling. Smaller batches admit fewer
   helpers. Pressure can shrink the pool even while demand stays high.

The current grains are 250,000 iterations and 2 MiB per transfer slice.
The iteration count budgets 50 µs for a start at five iterations per
nanosecond. These are cost estimates, separate from the proof. A single
sum needs two full grains. The copy benchmark includes initialization and
verification, so it cannot isolate the crossover of a particular libc copy.

## Native measurements

The [three-host run](https://github.com/medz/dartc/actions/runs/49080419744) used
[1a825237](https://github.com/medz/dartc/commit/1a8252375a57b5404e9162647738f778d2ea24aa).
Each row compares two executables built by that revision on the named
host. All pairs, sums and hashes reported `backend=ssa`. The copy uses
the mixed bridge in the automatic build. The serial transfer uses the
existing compiler. Follow each host link for all workload sizes and build logs.

| Native host | Helpers observed | Overlap lower bound | One helper | First clear gain per side, 160 pairs |
| --- | ---: | ---: | ---: | --- |
| [macos-arm64](https://github.com/medz/dartc/actions/runs/49080419744/job/150973939572) | 3 | 19.79 ms | 37.38 ms | 500k (faster 51.5%) |
| [linux-arm64](https://github.com/medz/dartc/actions/runs/49080419744/job/150973939295) | 4 | 10.27 ms | 27.65 ms | 250k (faster 43.6%) |
| [linux-x64](https://github.com/medz/dartc/actions/runs/49080419744/job/150973939545) | 4 | 11.05 ms | 17.38 ms | 250k (faster 51.8%) |

Each time is the median followed by the second-highest time minus the
second-lowest. Inputs shorter than 250,000 terms per side do not start
a worker and cannot establish a parallel crossover. The small
pair sums 100 and 101 terms. The large pair sums 60 million and 60 million
plus one. The uneven pair keeps the first sum and shortens the second
to 101 terms. The 14 hashes each advance a state about 30 million times.
The seeded sums alternate two million and half a million iterations.
Unless stated otherwise, the second build uses `--parallel=auto`.

| Host | Program | Serial time / spread | Parallel time / spread | Peak RSS, serial → parallel | Verdict |
| --- | --- | ---: | ---: | ---: | --- |
| macos-arm64 | Tiny pair | 8.55 ms / 5.92 ms | 12.94 ms / 8.5 ms | 1.3 MiB → 1.31 MiB | inconclusive |
| macos-arm64 | Uneven pair | 72.55 ms / 84.04 ms | 43.52 ms / 15.74 ms | 1.31 MiB → 1.47 MiB | inconclusive |
| macos-arm64 | Large pair | 123.9 ms / 73.44 ms | 43.19 ms / 52.16 ms | 1.31 MiB → 1.44 MiB | inconclusive |
| macos-arm64 | Large pair, one helper | 107.63 ms / 26.36 ms | 54.33 ms / 11.13 ms | 1.31 MiB → 1.34 MiB | inconclusive |
| macos-arm64 | 14 hashes | 624.78 ms / 62.23 ms | 250.39 ms / 17.28 ms | 1.31 MiB → 1.39 MiB | faster 59.9% |
| macos-arm64 | 240 seeded sums | 244.66 ms / 70.47 ms | 132.65 ms / 32.12 ms | 1.42 MiB → 1.41 MiB | inconclusive |
| macos-arm64 | 8 MiB copy | 34.32 ms / 7.51 ms | 34.3 ms / 6.19 ms | 17.5 MiB → 17.59 MiB | inconclusive |
| macos-arm64 | 8 MiB overlap | 22.93 ms / 5.88 ms | 24.46 ms / 4.41 ms | 9.52 MiB → 9.52 MiB | inconclusive |
| linux-arm64 | Tiny pair | 8.66 ms / 929 µs | 8.76 ms / 1.81 ms | 1004 KiB → 1008 KiB | inconclusive |
| linux-arm64 | Uneven pair | 47.62 ms / 614 µs | 19.6 ms / 904 µs | 1004 KiB → 1.36 MiB | faster 58.8% |
| linux-arm64 | Large pair | 83.07 ms / 845 µs | 26.35 ms / 435 µs | 1004 KiB → 1.42 MiB | faster 68.3% |
| linux-arm64 | Large pair, one helper | 83.22 ms / 446 µs | 40.23 ms / 762 µs | 1.04 MiB → 1.36 MiB | faster 51.7% |
| linux-arm64 | 14 hashes | 383.64 ms / 647 µs | 118.81 ms / 879 µs | 1004 KiB → 1.36 MiB | faster 69.0% |
| linux-arm64 | 240 seeded sums | 146 ms / 1.19 ms | 64.65 ms / 822 µs | 1.04 MiB → 1.36 MiB | faster 55.7% |
| linux-arm64 | 8 MiB copy | 31.76 ms / 468 µs | 30.38 ms / 1.01 ms | 17.56 MiB → 17.57 MiB | inconclusive |
| linux-arm64 | 8 MiB overlap | 28.64 ms / 743 µs | 28.42 ms / 1.59 ms | 9.56 MiB → 9.57 MiB | inconclusive |
| linux-x64 | Tiny pair | 6.58 ms / 207 µs | 6.69 ms / 591 µs | 1.57 MiB → 1.61 MiB | inconclusive |
| linux-x64 | Uneven pair | 33.92 ms / 2.64 ms | 14.32 ms / 489 µs | 1.57 MiB → 2.02 MiB | faster 57.8% |
| linux-x64 | Large pair | 64.35 ms / 4.59 ms | 23.95 ms / 3.15 ms | 1.64 MiB → 2.09 MiB | faster 62.8% |
| linux-x64 | Large pair, one helper | 62.47 ms / 1.6 ms | 25.12 ms / 1.58 ms | 1.64 MiB → 1.89 MiB | faster 59.8% |
| linux-x64 | 14 hashes | 390.16 ms / 16.08 ms | 118.08 ms / 5.68 ms | 1.61 MiB → 2.03 MiB | faster 69.7% |
| linux-x64 | 240 seeded sums | 93.5 ms / 6.65 ms | 49.64 ms / 2.8 ms | 1.64 MiB → 2.07 MiB | faster 46.9% |
| linux-x64 | 8 MiB copy | 20.95 ms / 1.17 ms | 19.98 ms / 1.37 ms | 18.14 MiB → 18.14 MiB | inconclusive |
| linux-x64 | 8 MiB overlap | 17.25 ms / 373 µs | 17.2 ms / 253 µs | 10.14 MiB → 10.13 MiB | inconclusive |

Whole file and text bytes are shown as `file / text`. The fixed team
omits pressure queries. The automatic images contain the thread pool,
worker entries and synchronization imports.

| Host | Program | Serial bytes | Parallel bytes |
| --- | --- | ---: | ---: |
| macos-arm64 | Large pair | 33110 / 804 | 33478 / 3080 |
| macos-arm64 | Large pair, one helper | 33110 / 804 | 33430 / 2680 |
| macos-arm64 | 14 hashes | 33111 / 804 | 33479 / 3852 |
| macos-arm64 | 240 seeded sums | 33113 / 668 | 33481 / 2980 |
| macos-arm64 | 8 MiB copy | 115322 / 69464 | 115690 / 71820 |
| linux-arm64 | Large pair | 3456 / 964 | 7464 / 3268 |
| linux-arm64 | Large pair, one helper | 3456 / 964 | 6640 / 2840 |
| linux-arm64 | 14 hashes | 3456 / 964 | 8232 / 4036 |
| linux-arm64 | 240 seeded sums | 3312 / 820 | 7368 / 3172 |
| linux-arm64 | 8 MiB copy | 104096 / 69644 | 108048 / 72028 |
| linux-x64 | Large pair | 3440 / 952 | 7816 / 3624 |
| linux-x64 | Large pair, one helper | 3440 / 952 | 6912 / 3120 |
| linux-x64 | 14 hashes | 3456 / 968 | 9032 / 4840 |
| linux-x64 | 240 seeded sums | 3296 / 808 | 7752 / 3560 |
| linux-x64 | 8 MiB copy | 111488 / 74040 | 115856 / 76840 |

### Compiler costs

With the verified v0.6.2 seed, `tool/build.dart` first builds an executable
that understands the new flag. That compiler builds itself once with
parallelism enabled. A compatible seed only needs the latter build.

| Host | Base time | Bootstrap time | Rebuild time | Base → final bytes |
| --- | ---: | ---: | ---: | ---: |
| macos-arm64 | 121.0 s | 101.9 s | 90.5 s | 16779126 → 16270262 |
| linux-arm64 | 98.5 s | 93.5 s | 98.6 s | 17112976 → 16611392 |
| linux-x64 | 84.0 s | 77.0 s | 74.2 s | 18267712 → 17638528 |

The following self-builds compile the same entry with symbols. Each cell
contains one wall time and peak RSS. The old dispatcher used `--workers=2`.
The two current compilers both target an executable with `--parallel`.
These are single runs on shared hosts. They cannot establish a speedup.
Worker CPU comes from a separate probe run. The single Linux x64 run
was slower with the native compiler. The [six-round comparison](https://github.com/medz/dartc/actions/runs/49082053908)
alternates build order to check how much these differences vary.

| Host | Old dispatcher | Serial compiler | Native compiler | Joins | Worker CPU |
| --- | ---: | ---: | ---: | ---: | ---: |
| macos-arm64 | 1.71 min, 2.22 GiB | 1.47 min, 1.66 GiB | 1.76 min, 1.7 GiB | 3 | 38.89 ms |
| linux-arm64 | 1.62 min, 2.49 GiB | 1.6 min, 1.64 GiB | 1.64 min, 1.64 GiB | 3 | 21.37 ms |
| linux-x64 | 1.29 min, 2.52 GiB | 1.29 min, 1.65 GiB | 1.46 min, 1.64 GiB | 4 | 20.97 ms |

The current serial, parallel and instrumented compilers emitted identical
files on each host. The previous revision used a different code generator.

| Host | Bytes with symbols | SHA-256 of each of the three matching files |
| --- | ---: | --- |
| macos-arm64 | 18354278 | `2f45a223e9e9e2abfb503aeb21225592f84c97b60e10eefbf3af4f94f72660e3` |
| linux-arm64 | 18970448 | `1eb4859a8bcbba349d845edbc96faaaa889ce24592a4f2b6ab8bda493acba712` |
| linux-x64 | 19997584 | `3c20b4e62fbb7829b96dc3c9e1ca5f11cc9dc61fa4f43865b029c84504b5f104` |

### What changed during measurement

[The initial scheduler](https://github.com/medz/dartc/actions/runs/49070779020/job/150943580642)
queried CPU availability for each submission. On Linux x64, 160 pairs
of 250,000, 300,000 and 400,000 terms each took 33.2%, 36.9% and 28.5%
longer than the serial build. [Sampling less often](https://github.com/medz/dartc/actions/runs/49072420983/job/150948820246)
removed that regression. The [ARM64 comparison](https://github.com/medz/dartc/actions/runs/49072420983/job/150948820422)
also showed a slowdown against the older parallel build, including below
the thread threshold. That made the loop itself worth examining.

The range now enters at the test and falls through from the body. On both
architectures this leaves one branch in the hot loop. It also avoids keeping
a second copy of the function when all uses have been replaced. This affects
even a single range on the caller. Improvements below the thread threshold
come from code generation. Above it, the comparison with the default
measures both changes together. The fixed-helper runs use the same range
body and keep the team smaller.

[A previous run](https://github.com/medz/dartc/actions/runs/49074449341)
on [b756ad2a](https://github.com/medz/dartc/commit/b756ad2a0836aa81375527e4f1358a4f9e3bcc34)
illustrates host variability. The large pair improved by 70.4% on Linux
ARM64 and 76.9% on Linux x64. On hosted macOS it had at least 21.83 ms
of overlap, yet the timing spread made the speed comparison inconclusive.
The 14 hashes improved by 60.2% there. Observing threads alone cannot
establish a speedup.

[Before the driver separated analysis from emission](https://github.com/medz/dartc/actions/runs/49077019832),
six alternating self-builds on the local Mac went from 43.62 to 44.58 s
and from 2359.5 to 2582.5 MiB median peak RSS. The resolver's stack and
the compilation plan both kept source data live. In a diagnostic build,
unwinding the resolver alone still peaked at 2551 MiB. Doing that and
passing only the prepared bridge output peaked at 1692 MiB.

The [driver](../src/lib/src/driver/compile.dart) now returns from the
resolver after translation and hands off the MIR and the symbol tables.
This still lets the final imports choose which bridge functions to emit.
The repeated measurements below use that production path without probes.

### A larger host and C references

On macOS 27.2.1 on an Apple M3 Max (10 performance and four efficiency cores),
the automatic build used 14 helpers for the large pair. At least 2.51 ms
of execution overlapped.
One fixed helper overlapped the caller for at least 16.35 ms.
The first clear gain with 160 pairs was at 250,000 terms per side,
from 48.51 ms to 17.99 ms.

The tiny pair took 3.23 ms → 3.77 ms (inconclusive).
The 8 MiB copy took 14.83 ms → 14.95 ms (inconclusive).
The overlapping move took 13.81 ms → 14.09 ms (inconclusive).

| Program | File / text bytes | Median | Spread | Peak RSS |
| --- | ---: | ---: | ---: | ---: |
| Dart, large pair, serial | 33110 / 804 | 70.27 ms | 2.21 ms | 1.63 MiB |
| Dart, large pair, one helper | 33430 / 2680 | 21.37 ms | 725 µs | 1.66 MiB |
| Dart, large pair, auto | 33478 / 3080 | 8.15 ms | 544 µs | 1.98 MiB |
| C, large pair, serial | 33464 / 260 | 4.15 ms | 895 µs | 1.73 MiB |
| C, large pair, one helper | 33640 / 432 | 4.08 ms | 1.18 ms | 1.75 MiB |
| Dart, 14 hashes, serial | 33111 / 804 | 468.25 ms | 6.76 ms | 1.59 MiB |
| Dart, 14 hashes, auto | 33479 / 3852 | 53.46 ms | 7.43 ms | 1.91 MiB |
| C, 14 hashes, serial | 33656 / 288 | 353.61 ms | 8.79 ms | 1.75 MiB |
| C, 14 hashes, 13 helpers | 33736 / 416 | 42.23 ms | 5.05 ms | 1.97 MiB |

Apple Clang 21 replaces the sum loop with a closed form. Starting a thread
for that expression has no measurable payoff. The hash still loops. Clang
uses subtraction and a shifted add for `h * 31 + n`, where dartc emits a
multiply and an add. The C cases start threads once and have no adaptive
pool. These differences matter when comparing both time and code size.

<details>
<summary>C programs used for the two comparisons</summary>

Build each with `clang -O2 -g0 -fwrapv -pthread -DPAR=0` and again with
`-DPAR=1`. Run without arguments.

```c
#include <inttypes.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>

typedef struct { pthread_t thread; int64_t x; } Job;

__attribute__((noinline)) int64_t squares(int64_t n) {
  int64_t sum = 0;
  for (; n > 0; --n) sum += n * n;
  return sum;
}

static void *run(void *p) {
  Job *j = p;
  j->x = squares(j->x);
  return NULL;
}

static int64_t pair(int64_t n, int64_t m) {
  Job j = {0, n};
  int started = PAR && n >= 250000 && m + 1 >= 250000 &&
                pthread_create(&j.thread, NULL, run, &j) == 0;
  if (!started) run(&j);
  int64_t b = squares(m + 1);
  if (started && pthread_join(j.thread, NULL)) abort();
  return j.x + b;
}

int main(int argc, char **argv) {
  int k = argc - 1;
  int64_t n = k < 2 ? 60000000 : k == 2 ? 100 : (k - 2) * 25000;
  int64_t result = 0;
  for (int i = 0; i < (k < 3 ? 1 : 160); ++i)
    result += pair(n, k == 1 ? 100 : n);
  printf("%" PRId64 "\n", result);
}
```

```c
#include <inttypes.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
typedef struct { pthread_t id; uint64_t n, h; int started; } Job;

static void *run(void *ptr) {
  Job *j = ptr;
  uint64_t h = 37;
  for (uint64_t n = j->n; n; --n) h = h * 31 + n;
  j->h = h;
  return NULL;
}

int main(int argc, char **argv) {
  Job jobs[14];
  for (int i = 0; i < 14; ++i) {
    Job *j = jobs + i;
    j->n = 30000000 + argc - 1 + i;
    j->started = PAR && i < 13 && !pthread_create(&j->id, NULL, run, j);
    if (!j->started) run(j);
  }
  uint64_t total = 0;
  for (int i = 0; i < 14; ++i) {
    if (jobs[i].started && pthread_join(jobs[i].id, NULL)) abort();
    total += jobs[i].h;
  }
  printf("%" PRIu64 "\n", total);
}
```

</details>

### Building the compiler on the larger host

The same host built the base compiler in 48.4 s (16,762,710 bytes).
Bootstrapping took 48.3 s and the rebuild took 45.1 s (16,270,262 bytes).
The [v0.6.2 seed](https://github.com/medz/dartc/releases/tag/v0.6.2) predates
this option. It needs the extra bootstrap pass once to produce a compiler
that can generate its own workers. [Later builds](../tool/build.dart)
use a single pass with a seed that understands the flag.

The three builds with symbols took 48.68 s (2.3 GiB) with the old dispatcher,
48.09 s (1.7 GiB) with the current serial compiler and 47.82 s (1.71 GiB)
with native scheduling. The probe measured 6.16 ms of worker CPU across
3 joins. The three current outputs shared SHA-256
`55312d3efea3917fd04d892131332432da581c6baff9a335ffc51dd5ace0be5c`.
Native work here consists of disjoint SDK transfers. Analysis, allocation,
collection and code generation still run on the owner. The wall-time
differences cannot be attributed to the worker CPU.

### Repeated compiler builds

On the same Mac we alternated the order in each round. The previous
compiler used `--workers=2` and the new compiler used `--parallel`. Both
compiled the same embedded entry with `--symbols --report-backend`.
Peak RSS is from `/usr/bin/time -l`. Each compiler reproduced its own
output in all six rounds. The native hash matches the one above.

| Round | First | Previous time | Native time | Previous peak RSS | Native peak RSS |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | Previous | 46.13 s | 47.38 s | 2357.0 MiB | 1740.9 MiB |
| 2 | Native | 48.23 s | 47.53 s | 2357.7 MiB | 1746.3 MiB |
| 3 | Previous | 48.04 s | 48.01 s | 2355.7 MiB | 1746.2 MiB |
| 4 | Native | 46.90 s | 46.97 s | 2359.3 MiB | 1744.8 MiB |
| 5 | Previous | 46.83 s | 47.52 s | 2358.3 MiB | 1745.9 MiB |
| 6 | Native | 48.54 s | 46.60 s | 2363.4 MiB | 1742.4 MiB |
| Median | | 47.47 s | 47.45 s | 2358.0 MiB | 1745.4 MiB |

The change in median time (−0.04%) is inside the run-to-run variation.
Median peak RSS fell 25.98%. The comparison spans the whole compiler change, including
the removal of the per-compilation isolate dispatcher. It does not
measure the contribution of workers in isolation.

### Helper count and CPU cost

Each row on the same Mac runs the [14 hashes](../test/parallel/group.dart)
under the indicated `--parallel` policy in strict SSA mode. A hash carries
state, so one hash can occupy only one participant. Unlike the sum, this
test cannot benefit from a specialized range loop. No policy can use more
than 13 helpers for these 14 jobs.

Recompiling these eight policies with the measured revision reproduced
the files from the [width sweep](https://github.com/medz/dartc/commit/7446f815bd183b80c889656e3d191451a4a3d9bd) byte for byte.
The first launch is a warmup. Eleven rounds rotate the starting policy,
including a second copy of the serial binary. Every launch checks the
output. The verdict uses the serial control and the spread rule above.
CPU is the median user plus system time of the entire process from
`/usr/bin/time -l`, reported in hundredths of a second. It counts work
on all threads. Elapsed time also includes launching the timing utility.

| Policy | File / text bytes | Wall time / spread | CPU | Peak RSS | Against serial |
| --- | ---: | ---: | ---: | ---: | --- |
| `0` | 33111 / 804 | 460.44 ms / 4.00 ms | 450 ms | 1.56 MiB | — |
| `1,none` | 33431 / 3452 | 236.93 ms / 1.89 ms | 460 ms | 1.59 MiB | faster 48.5% |
| `2,none` | 33431 / 3452 | 170.64 ms / 1.08 ms | 460 ms | 1.63 MiB | faster 62.9% |
| `3,none` | 33431 / 3452 | 137.75 ms / 0.73 ms | 460 ms | 1.66 MiB | faster 70.1% |
| `6,none` | 33431 / 3452 | 71.67 ms / 3.34 ms | 460 ms | 1.75 MiB | faster 84.4% |
| `9,none` | 33431 / 3452 | 71.09 ms / 2.51 ms | 470 ms | 1.81 MiB | faster 84.6% |
| `13,none` | 33431 / 3452 | 51.64 ms / 3.77 ms | 500 ms | 1.92 MiB | faster 88.8% |
| `auto` | 33479 / 3852 | 51.93 ms / 3.89 ms | 500 ms | 1.98 MiB | faster 88.7% |
| Serial control | 33111 / 804 | 458.84 ms / 8.37 ms | 450 ms | 1.56 MiB | — |

Moving from six helpers to nine still leaves some participants with two
indivisible hashes. The small difference between those medians is inside
the observed spread. With 13 helpers every hash can start at once. The
automatic policy came within 0.29 ms of that fixed team's median. Reducing
elapsed time from 460.44 ms to 51.93 ms cost about 50 ms more total CPU
time and 0.42 MiB more peak RSS. A CPU budget and a latency target can
therefore favor different team sizes even for the same program.

### Invariant arguments and repeated copies

The [earlier binaries](https://github.com/medz/dartc/commit/0b650155ff63d2a75da14897f34b36a343b7e0c9)
for both of these programs also match those from the measured revision byte for byte.
On the same host two strict SSA reductions each have an invariant factor.
One also has an explicit initial accumulator. Their shared executable
grew from 33,112 to 33,480 bytes (640 to 2,992 text bytes).
The two invocations use zero and one argument respectively.

The second program reuses a disjoint pair of arrays. Each transfer moves
the stated MiB plus five bytes to an unaligned destination. The program
reads back the changing last byte on every transfer and checks the rest
once per page. The serial and automatic executables used 131,757 and
148,525 bytes (78,976 and 81,332 text bytes). One additional Mach-O
page accounts for most of the file growth.

| Program | Iterations or copies | Serial time / spread | Auto time / spread | Peak RSS | Verdict |
| --- | ---: | ---: | ---: | ---: | --- |
| Scaled | 30,000,000 | 20.82 ms / 564 µs | 5.69 ms / 649 µs | 1.63 MiB → 1.98 MiB | faster 72.7% |
| Seeded | 30,000,001 | 20.99 ms / 992 µs | 5.99 ms / 738 µs | 1.63 MiB → 1.97 MiB | faster 71.5% |
| 2 MiB | 128 | 7.91 ms / 1.12 ms | 8.03 ms / 903 µs | 5.78 MiB → 5.86 MiB | inconclusive |
| 4 MiB | 128 | 11.93 ms / 852 µs | 11.43 ms / 1.26 ms | 9.89 MiB → 9.86 MiB | inconclusive |
| 8 MiB | 64 | 13.24 ms / 1 ms | 12.33 ms / 1.41 ms | 17.8 MiB → 17.89 MiB | inconclusive |
| 16 MiB | 32 | 14.8 ms / 712 µs | 12.32 ms / 1.1 ms | 33.8 MiB → 34.02 MiB | faster 16.7% |
| 32 MiB | 16 | 17.54 ms / 1.14 ms | 14.28 ms / 1.23 ms | 65.78 MiB → 66.22 MiB | faster 18.6% |
| 64 MiB | 8 | 31.84 ms / 6.99 ms | 18.6 ms / 882 µs | 129.84 MiB → 130.27 MiB | inconclusive |

<details>
<summary>Additional Dart inputs</summary>

```dart
int sum(int factor, int n) => n < 1 ? 0 : factor * n + sum(factor, n - 1);
int seeded(int n, int acc, int bias) => 0 < n ? seeded(n - 1, acc + n * bias, bias) : acc;
void main(List<String> args) {
  final n = 30000000 + args.length;
  if (args.length == 0) {
    print(sum(3, n));
  } else {
    print(seeded(n, 17, 7));
  }
}
```

Pass the size in MiB and the number of transfers from the table.

```dart
import 'dart:typed_data';

void main(List<String> args) {
  final n = int.parse(args[0]) * (1 << 20) + 5;
  final times = int.parse(args[1]);
  final src = Uint8List(n);
  final dst = Uint8List(n + 1);
  var sum = 0;
  for (var i = 0; i < n; i += 4096) {
    src[i] = i >> 12;
  }
  for (var i = 0; i < times; ++i) {
    src[n - 1] = i;
    dst.setRange(1, n + 1, src);
    sum += dst[n];
  }
  for (var i = 0; i < n; i += 4096) {
    if (dst[i + 1] != ((i >> 12) & 255)) throw StateError('mismatch');
  }
  print(sum);
}
```

</details>

### The public interface and competing callers

On macOS the native compiler library and the CLI produced byte-identical
[14-hash programs](../test/parallel/group.dart) under each of four policies.
With the [probe](../test/parallel/observe.c) reporting eight available CPUs
at zero load, `0`, `auto`, `2,none` and `2,4` gave 0, 8, 2 and 4 joined helpers
respectively. All printed `2659896744639301415`.

With the same probe, one available CPU and a simulated load of 100,
`auto` stayed serial and `1,auto` ran one helper. With eight idle CPUs
both used eight. Under the two conditions `1,none` used one helper in
each run and `0,3` used zero and three. These test the policy decisions.
The Linux single-CPU test restricts the real process affinity.

A separate mixed command ran three explicit `Isolate.run` clients while
the caller evaluated the same recurrence with a different input. Each
client ran nine pairs. A final microtask ran one more pair after
`Future.wait`. In all three runs each with `auto`, `2,none` and `0`, the
results matched an iterative version of the recurrence run by the Dart
SDK. Both native policies used the SSA worker for the two-argument hash.
The serial program kept the same SSA caller without a worker.

### Existing workloads

In [the existing benchmarks](programs), `kept` (33142 / 2912 bytes) and
`lists` (33143 / 2436) produced identical files with the baseline, default
and automatic builds. Both ran. Strict SSA builds kept the same positioned
refusals remained for `record_sum:5:6` and `sum:3:6` (main), `sieve:30:3`
and `trees:14:3` (for loops), and the [applications](run.dart)
`format:9:10` (async entry) and `markdown:18:14` (unsupported entry).

### Compiler output controls

On macOS we also compiled eight programs in strict SSA mode for each
of the three targets. The [base compiler](https://github.com/medz/dartc/commit/fcc45c4cd1f641095023b3b18f56bfc54e7e652c)
produced identical bytes with `--workers=1` and `--workers=2` in all 24
comparisons. The current compiler produced identical bytes with the default
and `--parallel=0` in all 24. Across revisions, [pair and throws](../test/parallel)
and [kept and lists](programs) were identical. For group, batches, serial
and private the bytes differed on each target. All 12 differences vanished
when both compilers used `--no-simplify-mir`.

For example, in [group](../test/parallel/group.dart) the base compiler's
ARM64 code pushes a 16-byte frame at every recursive hash call. It ran
out of stack on the Mac at the full input. [Exposing the tail return](../pub/dartc_optimize/lib/dartc_optimize.dart)
allows a jump that reuses the frame. Both current modes finish. The timing
comparison above uses the current optimizer on both sides.

We inspected the dynamic imports of the same hash program with
`dyld_info -imports` for Mach-O and `objdump -T` for ELF. Fixed `2,none`
and `2,2` produced identical binaries. They use pthreads and omit the clock,
CPU and load queries. Zero helpers with `0,0` omit both sets of imports.

## Selection and coverage

| Packages | Work exercised on each target | Boundary |
| --- | --- | --- |
| [dartc](../pub/dartc/lib/src/api/options.dart), [dartc_driver](../pub/dartc_driver/lib/src/parallel.dart) | [CLI and policy tests](../test/parallel_test.dart), [mixed calls](../test/parallel/mixed.dart), compiler self-build | The default and zero produce identical serial bytes. A host compiler's policy and the policy requested for its output are independent. |
| [dartc_frontend](../pub/dartc_frontend/lib/dartc_frontend.dart), [dartc_ir](../pub/dartc_ir/lib/mir.dart) | [Local scalar state](../test/parallel/private.dart), [argument effects, dependencies, heap access and indirect calls](../test/parallel/serial.dart), [typed catch](../test/parallel/throws.dart) | Only known scalar call trees can cross a thread boundary. The analyzer, callbacks, managed allocations, binding order and exceptions stay on the owner. |
| [dartc_optimize](../pub/dartc_optimize/lib/src/parallel.dart), [dartc_lowering](../pub/dartc_lowering/lib/dartc_lowering.dart) | [Independent recurrences](../test/parallel/group.dart), [wrapped reductions](../test/parallel/pair.dart), [alternating seeded sums](../test/parallel/batches.dart), [nested calls](../pub/dartc_optimize/test/parallel_test.dart) | A recurrence with a carried hash remains ordered internally. An index-only sum with a neutral exit can split. A worker never starts another batch. |
| [dartc_isa](../pub/dartc_isa/lib/allocation.dart), [dartc_aarch64](../pub/dartc_aarch64/lib/), [dartc_x86_64](../pub/dartc_x86_64/lib/) | [Floating and integer arguments](../test/parallel/roots.dart), [C caller](../test/parallel/roots.c), live results in the 14-call group | The native ABI carries raw scalar bits. A call that uses another's result waits for it. |
| [dartc_object](../pub/dartc_object/lib/src/native.dart), [dartc_linker](../pub/dartc_linker/lib/), [dartc_macos](../pub/dartc_macos/lib/), [dartc_linux](../pub/dartc_linux/lib/) | Executed Mach-O and ELF images and C-linked objects from the [native tests](../test/parallel_test.dart) | Entry addresses are real relocations. Unselected images omit the pool and its imports. |
| [dartc_runtime](../pub/dartc_runtime/lib/src/threads.dart), [dartc_ffi](../pub/dartc_ffi/lib/) | [Disjoint and overlapping transfers](../test/parallel/transfer.dart), failed and partial starts, reuse, retirement and C return | The owner retains storage until publication. Overlap uses one memmove. [External buffers](../test/parallel/outside.dart) and unknown calls remain serial. |
| [dartc_assets](../pub/dartc_assets/test/assets_test.dart), [dartc_hooks](../pub/dartc_hooks/test/hooks_test.dart) | [Command tests](../test/command_test.dart) compile hooks with the selected mode and exercise code assets | Hooks consume earlier metadata and may write files. Preserve dependency order, supply ownership and policy-specific cache identity. |

## Design references

The supported schedules are flat. The owner knows the full job table at
submission, and a worker cannot submit another batch. A shared cursor
therefore needs no per-thread queues and no work-stealing protocol. The
cost is a short critical section on each claim and publication. Its cost
matters for small slices, which is why the owner can skip dispatch and
why the number of claims is bounded. A native thread per call would also
pay startup costs repeatedly in the alternating workload. Waiting on a
condition variable keeps a reusable team idle between submissions.

[Polly](https://polly.llvm.org/) motivates checking dependence and iteration
domains before changing execution order. The supported domains here are
one-dimensional countdowns and contiguous, disjoint byte ranges.
[Tapir](https://c.wsmoses.com/papers/tapir.pdf) describes explicit parallel
control flow. A single synchronous submission and join suffice for these
closed groups. Work cannot escape its owner's frame.

[Adaptive Scheduling with Parallelism Feedback](https://www.microsoft.com/en-us/research/publication/adaptive-scheduling-with-parallelism-feedback/)
and [Adaptive Work Stealing with Parallelism Feedback](https://people.csail.mit.edu/kunal/adapt-theory.pdf)
separate useful demand from processor availability. Here demand is the
number of independent jobs and full grains. The runtime samples online
processors, [Linux affinity](https://man7.org/linux/man-pages/man2/sched_getaffinity.2.html),
the host load average and creation latency at batch boundaries. A shared
cursor lets a faster participant take more slices. The papers' theoretical
bounds require a different scheduler and do not apply to this estimate.
[Formal scope](../formal/README.md#native-call-groups-and-ranges)
