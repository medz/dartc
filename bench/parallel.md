# Native parallelism

On the 14-core M3 Max, 14 independent hashes took 460.44 ms on the caller and
51.93 ms with threads, which used 0.42 MiB more peak RSS. Short inputs
show why the workload matters.

## Method

Recorded at [1a825237](https://github.com/medz/dartc/commit/1a8252375a57b5404e9162647738f778d2ea24aa).

Threads were an option then, `--parallel`, which counted them without the caller.
Now they are the default, and `--threads` limits them with the caller. The fixed
teams and resident threads of these tables are gone, and copies alone no longer
[bring threads](../ARCHITECTURE.md#native-parallelism) into a program.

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
3. Aim for the minimum of remaining work, the configured ceiling and the
   budget. A start that takes over 250 µs stops further growth for the batch.
   A failed start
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

Each row compares two executables built by one revision on the named host, in a
[run on three hosts](https://github.com/medz/dartc/actions/runs/49080419744).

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
| linux-arm64 | Tiny pair | 8.66 ms / 929 µs | 8.76 ms / 1.81 ms | 1004 KiB → 1008 KiB | inconclusive |
| linux-arm64 | Uneven pair | 47.62 ms / 614 µs | 19.6 ms / 904 µs | 1004 KiB → 1.36 MiB | faster 58.8% |
| linux-arm64 | Large pair | 83.07 ms / 845 µs | 26.35 ms / 435 µs | 1004 KiB → 1.42 MiB | faster 68.3% |
| linux-arm64 | Large pair, one helper | 83.22 ms / 446 µs | 40.23 ms / 762 µs | 1.04 MiB → 1.36 MiB | faster 51.7% |
| linux-arm64 | 14 hashes | 383.64 ms / 647 µs | 118.81 ms / 879 µs | 1004 KiB → 1.36 MiB | faster 69.0% |
| linux-arm64 | 240 seeded sums | 146 ms / 1.19 ms | 64.65 ms / 822 µs | 1.04 MiB → 1.36 MiB | faster 55.7% |
| linux-x64 | Tiny pair | 6.58 ms / 207 µs | 6.69 ms / 591 µs | 1.57 MiB → 1.61 MiB | inconclusive |
| linux-x64 | Uneven pair | 33.92 ms / 2.64 ms | 14.32 ms / 489 µs | 1.57 MiB → 2.02 MiB | faster 57.8% |
| linux-x64 | Large pair | 64.35 ms / 4.59 ms | 23.95 ms / 3.15 ms | 1.64 MiB → 2.09 MiB | faster 62.8% |
| linux-x64 | Large pair, one helper | 62.47 ms / 1.6 ms | 25.12 ms / 1.58 ms | 1.64 MiB → 1.89 MiB | faster 59.8% |
| linux-x64 | 14 hashes | 390.16 ms / 16.08 ms | 118.08 ms / 5.68 ms | 1.61 MiB → 2.03 MiB | faster 69.7% |
| linux-x64 | 240 seeded sums | 93.5 ms / 6.65 ms | 49.64 ms / 2.8 ms | 1.64 MiB → 2.07 MiB | faster 46.9% |

Whole file and text bytes are shown as `file / text`. The fixed team
omits pressure queries. The automatic images contain the thread pool,
worker entries and synchronization imports.

| Host | Program | Serial bytes | Parallel bytes |
| --- | --- | ---: | ---: |
| macos-arm64 | Large pair | 33110 / 804 | 33478 / 3080 |
| macos-arm64 | Large pair, one helper | 33110 / 804 | 33430 / 2680 |
| macos-arm64 | 14 hashes | 33111 / 804 | 33479 / 3852 |
| macos-arm64 | 240 seeded sums | 33113 / 668 | 33481 / 2980 |
| linux-arm64 | Large pair | 3456 / 964 | 7464 / 3268 |
| linux-arm64 | Large pair, one helper | 3456 / 964 | 6640 / 2840 |
| linux-arm64 | 14 hashes | 3456 / 964 | 8232 / 4036 |
| linux-arm64 | 240 seeded sums | 3312 / 820 | 7368 / 3172 |
| linux-x64 | Large pair | 3440 / 952 | 7816 / 3624 |
| linux-x64 | Large pair, one helper | 3440 / 952 | 6912 / 3120 |
| linux-x64 | 14 hashes | 3456 / 968 | 9032 / 4840 |
| linux-x64 | 240 seeded sums | 3296 / 808 | 7752 / 3560 |

### A larger host and C references

On macOS 27.2.1 on an Apple M3 Max (10 performance and four efficiency cores),
the automatic build used 14 helpers for the large pair. At least 2.51 ms
of execution overlapped.
One fixed helper overlapped the caller for at least 16.35 ms.
The first clear gain with 160 pairs was at 250,000 terms per side,
from 48.51 ms to 17.99 ms.

The tiny pair took 3.23 ms → 3.77 ms (inconclusive).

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

### Wide loops

Loops over typed data of the shared heap, on the M3 Max with macOS 27.3. Each
number is the best of seven runs in microseconds, for 60 million elements in all,
96 million where there are 16 million. Other work kept the load average at 9 to
24, so differences below a tenth tell nothing. `xor` is `to[i] = from[i] ^ mask`
and `sum` adds up, both with a `Uint32List`. `axpy` is `y[i] += a * x[i]` with a
`Float64List`. C is clang 21 with `-O2`, on four threads that each call starts.

| Loop, elements | One by one | Lanes | Lanes and threads | C one by one | C | C one by one, 4 threads | C, 4 threads |
| --- | --: | --: | --: | --: | --: | --: | --: |
| xor, 1000 | 28674 | 5327 | 5376 | 9563 | 3794 | 957679 | 944119 |
| xor, 1 million | 25652 | 4980 | 5287 | 10797 | 4532 | 3538 | 2864 |
| xor, 2 million | 25638 | 5076 | 2788 | 9683 | 4815 | 4702 | 3311 |
| xor, 16 million | 46468 | 11870 | 9628 | 23773 | 13757 | 12789 | 10408 |
| sum, 1000 | 16850 | 3305 | 3268 | 16837 | 2980 | 693635 | 689672 |
| sum, 1 million | 16612 | 3981 | 3971 | 16443 | 2284 | 5406 | 1880 |
| sum, 2 million | 16160 | 3973 | 1984 | 16690 | 2418 | 4824 | 1281 |
| sum, 16 million | 28536 | 7875 | 3418 | 27802 | 6074 | 7174 | 3398 |
| axpy, 1000 | 29133 | 10425 | 10497 | 11877 | 6750 | 887005 | 930859 |
| axpy, 1 million | 30051 | 17101 | 18485 | 16270 | 12953 | 19271 | 17457 |
| axpy, 2 million | 31619 | 17883 | 9778 | 17407 | 13712 | 15485 | 17437 |
| axpy, 16 million | 53695 | 32071 | 21151 | 33385 | 27975 | 24881 | 23022 |

A loop is divided from 4 MiB of one array on, so one million elements of `xor` and
`sum` stay on one thread. One million doubles would be 8 MB and are divided, but
under that load no core was free, and the pool left the work to the caller. Lanes
alone win most of the time for short lists and threads add to them only once a
thread has more to do than its start takes. With both, `xor` over 2 million
elements used 17.79 instead of 17.78 MB of resident memory at most.

The program with these loops has about 2 KB more code with `--parallel=auto`, and
none of it without. Emulated Linux x64 and Linux ARM64 give the same results as
macOS ARM64, with and without threads. Their times need their own hardware.

The rest of the distance to C in `axpy` is where the elements begin. C gets
them from `calloc` at a multiple of 16 bytes. The heap of dartc aligns objects
to 8, so half of all arrays begin in the middle of a vector, and some accesses
cross a cache line. The same dartc program over views that begin at either
place takes these times for 20 million elements (M3 Max, best of nine):

| Elements | Both at 16, µs | Both 8 past, µs |
| --- | ---: | ---: |
| 96 | 2290 | 3212 |
| 1000 | 2265 | 3215 |
| 1 million | 3731 | 4417 |

The loop of C, given elements 8 past, loses as much: 2165 becomes 2999 at 1000
elements. A second vector in each trip changed none of these times, so `axpy`
keeps one.

### Helper count and CPU cost

Each row on the same Mac runs the [14 hashes](../test/parallel/group.dart)
under the indicated `--parallel` policy. A hash carries
state, so one hash can occupy only one participant. Unlike the sum, this
test cannot benefit from a specialized range loop. No policy can use more
than 13 helpers for these 14 jobs.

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
