# Native parallelism

[Issue #392](https://github.com/medz/dartc/issues/392) covers all 17 packages
under `pub/` at [the starting revision](https://github.com/medz/dartc/tree/fcc45c4cd1f641095023b3b18f56bfc54e7e652c/pub).
The targets are macOS ARM64, Linux ARM64 and Linux x64.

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
automatic scheduler against the current one on each pair size instead
of timing the retired dispatcher.

[The program comparison](parallel.dart) alternates 11 launches of each
binary with a second copy of the serial binary as a control after warmup.
It checks every result. Time includes process startup, scheduling, teardown
and output. Peak RSS includes the whole process. See [the comparison
rule](compare.dart) for the spread and verdict. The first repeat size
that demonstrates a gain bounds the crossover for that workload. It is
not a universal break-even point.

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

[Polly](https://polly.llvm.org/) motivates checking dependence and iteration
domains before changing execution order. The supported domains here are
one-dimensional countdowns and contiguous, disjoint byte ranges.
[Tapir](https://c.wsmoses.com/papers/tapir.pdf) describes explicit parallel
control flow. A single synchronous submission and join suffice for these
closed groups. Work cannot escape its owner's frame.

[Adaptive Scheduling with Parallelism Feedback](https://www.microsoft.com/en-us/research/wp-content/uploads/2016/02/agreedy.pdf)
and [Adaptive Work Stealing with Parallelism Feedback](https://people.csail.mit.edu/kunal/adapt-theory.pdf)
separate useful demand from processor availability. Here demand is the
number of independent jobs and full grains. The runtime samples online
processors, [Linux affinity](https://man7.org/linux/man-pages/man2/sched_getaffinity.2.html),
the host load average and creation latency at batch boundaries. A shared
cursor lets a faster participant take more slices. The papers' theoretical
bounds require a different scheduler and do not apply to this estimate.
[Formal scope](../formal/README.md#native-call-groups-and-ranges)
