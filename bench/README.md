# Benchmarks

We compare executable size, peak memory use and elapsed time for the same programs compiled by dartc and the Dart SDK. With `build/dartc` built, run `dart run bench/run.dart` from the repository root. On Linux, measuring peak memory requires GNU `time` at `/usr/bin/time`.

`dart run bench/compare.dart --with=/path/to/dartc <before> [after] [-- <dartc options>]` compares two commits instead. Use the same verified native seed for both revisions and commit any build-driver source changes first. The comparison builds one native driver from this checkout and uses it to build each compiler from its own worktree under `.dart_tool/compare`. Both revisions must use the current workspace and standalone entry layout. The Dart SDK prepares dependencies. [Independent answers](heap.md#expected-outputs) check program output. It reports what the build tool tells, then builds every program here with both. It times them alternately with the earlier commit against itself as a control, and prints the `dartc-benchmark` block a pull request carries. A gain counts only when it exceeds the control's by twice the spread. `--runs=<n>` sets the rounds, 11 by default, and `--conformance` adds co19 for both commits with every test whose result changed. Remove a commit's worktree with `git worktree remove` when it is no longer needed.

A program names its arguments on a first line `// Arguments: …`. `lists` and `kept` exercise the heap: lists given back when the calls that build them end, and old objects that come to name young ones.

[Native parallelism](parallel.md) compares the generated serial and threaded
programs, checks thread overlap and measures a compiler rebuilding itself.

## Native references

[Native acceptance](../ARCHITECTURE.md#native-acceptance) applies to each
implementation that affects a generated program. Run on **macos-arm64**,
**linux-arm64** and **linux-x64**. Use a native machine and the compiler
built from the commit under review. Record default and strict backend
reports, or the actual SSA bodies exercised by a mixed or C caller.

Write the same work in C and the hot path in assembly, with one caller for
both. Use AArch64 on ARM64 and x86-64 on x64. Match input, outputs, lifetime,
allocation, error checks, order, concurrency and external calls. Inspect the
optimized C to ensure it still does the work. Keep the controls in a scratch
directory and publish the sources and exact build commands with the results.

To reproduce a complete comparison locally from reviewed measurement
notes, build `build/dartc` from the current commit and run
`dart run bench/compare.dart --references HEAD^ bench/lists.md`. The
[example](lists.md) names the fenced blocks for the program, expected
stdout, common caller, C function and two assembly variants. Only run
trusted notes. The tool builds the sources in a temporary directory, checks
both SSA executables and measures the strict one.

On the [manual CI workflow](../.github/workflows/ci.yml), set `references`
to the path of reviewed notes in the checkout, such as `bench/lists.md`,
and `parallel_base` to the full base commit. This builds the current
compiler on each native runner, then records one comparison per host in
the job summaries. This mode collects evidence, including regressions.

The [shared heap measurements](heap.md) also rebuild mixed callers with
a body contract and compare their exact CLI output against that build.

For custom callers, with the two controls and an independent expected stdout file
in `$work`, run the following at the candidate commit. Set `base` to the
revision before the change. This comparison times three programs at one
revision. The separate revision comparison above measures the change.

```sh
build/dartc "$work/program.dart" --report-backend -o "$work/default"
build/dartc "$work/program.dart" --only-ssa --report-backend -o "$work/program"
"$work/default" > "$work/observed" && cmp "$work/expected" "$work/observed"
clang -O2 -g0 -fwrapv "$work/caller.c" "$work/kernel.c" -o "$work/c"
clang -O2 -g0 "$work/caller.c" "$work/kernel.s" -o "$work/assembly"
dart run bench/compare.dart --references "$base" "$work/program" "$work/c" \
  "$work/assembly" "$work/expected" -- --only-ssa --report-backend
```

Arguments after the expected file go to all programs. Options after `--`
describe how the Dart program was built. The runner checks exit status and
exact stdout on warmup and every timed launch. It alternates the order within pairs and rotates the programs
with a second copy of C as a noise control. The table reports file and text
bytes, median elapsed time including process launch, spread and peak RSS.
Lengthen short workloads and measure the hot work separately. Report the
CPU, OS, tools, flags, input and repetitions. Show each loss and inconclusive
case. A speedup needs the control and spread test above.
The [heap runner](heap.md#raw-observations) repeats inconclusive native
comparisons in fresh batches after the first 16 launches.

### Pull requests

For changes to production Dart under `pub/`, paste the printed
`dartc-benchmark` blocks in the PR body. Use the full `before` hash, the
current PR head as `after`, `target`, `options` (an array, empty for
defaults), `program` and positive `microseconds` medians for `dartc`,
`c`, `assembly` and `control`. Compare each affected workload on each host.
The median must be at least as fast as C. Rerun noisy or inconclusive cases
before claiming parity. Include the measurements and commands alongside.

Only for **unaffected output**, replace `microseconds` with
`"unchanged": ["<before SHA-256>", "<after SHA-256>"]` in a control's
block. Hash the two actual artifacts and explain why their identical bytes
cover that host. This cannot qualify a new capability. A compiler-only change
also needs its own build measurements.

Run `dart tool/acceptance.dart "$base" pr.md` locally after committing.
CI reports changes to old callers, rejects new files or growth in `src/`,
and flags [copies detected by
Git](https://git-scm.com/docs/git-diff).
On ready PRs it checks the reported numbers and host coverage again when the
description or head changes. Review still checks independent design, the
actual artifacts and SSA ownership, equivalent work and reproducibility.
Keep timing out of unit tests.

## Results

On macOS ARM64, `dart_style` formatted its 82 library files and `markdown` rendered the formatter’s changelog. The small programs cover building and dropping lists, old objects refilled with young ones, prime sieving, tree allocation and the same integer sum with and without a record. Memory and time are medians of six runs.

| Program | Compiler | Size | Peak RSS | Time |
| --- | --- | ---: | ---: | ---: |
| dart_style | dartc | 3.85 MiB | 26.77 MiB | 115.15 ms |
| dart_style | Dart SDK | 9.57 MiB | 56.67 MiB | 101.72 ms |
| markdown | dartc | 1.11 MiB | 14.25 MiB | 43.44 ms |
| markdown | Dart SDK | 6.26 MiB | 19.34 MiB | 28.98 ms |
| kept | dartc | 96.58 KiB | 14.44 MiB | 121.52 ms |
| kept | Dart SDK | 5.45 MiB | 48.03 MiB | 95.11 ms |
| lists | dartc | 96.58 KiB | 6.28 MiB | 26.14 ms |
| lists | Dart SDK | 5.45 MiB | 16.27 MiB | 35.26 ms |
| record_sum | dartc | 128.67 KiB | 6.27 MiB | 29.23 ms |
| record_sum | Dart SDK | 5.45 MiB | 13.62 MiB | 29.43 ms |
| sieve | dartc | 96.58 KiB | 36.25 MiB | 133.51 ms |
| sieve | Dart SDK | 5.45 MiB | 80.34 MiB | 151.41 ms |
| sum | dartc | 128.66 KiB | 1.77 MiB | 15.43 ms |
| sum | Dart SDK | 5.45 MiB | 13.71 MiB | 30.4 ms |
| trees | dartc | 96.58 KiB | 34.19 MiB | 47.39 ms |
| trees | Dart SDK | 5.45 MiB | 53.82 MiB | 50.7 ms |
