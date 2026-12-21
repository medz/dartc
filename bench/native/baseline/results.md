# Native costs and remaining gaps

[Execution matrix](README.md) · [Methods](methods.md) ·
[Worker costs](parallel.md) · [SDK](sdk.md) · [Self-build](self.md)

The [per-workload data][report-native.csv] contain 649 combinations of target,
activity and case. Four had mismatched observed helper counts. Of the
rest, 99 were slower than optimized C, 377 were inconclusive and 169
were faster. This leaves [#285](https://github.com/medz/dartc/issues/285)
open for these inputs.

Each cell counts **slower / inconclusive / faster** in that order.
The [decision table][report-decisions.csv] uses the last row of each
`host,suite,case` group, `all` when extended, `initial` otherwise, or
`short` for a standalone rotation. It includes byte differences against
both references, the observed time difference against assembly and all
other views with a loss to C. Only C has an A/A arm. Among the 377
inconclusive comparisons, 18 had a loss in an initial subset or a batch
mean. For example, the Linux ARM64 whole stateful caller lost 0.67%
in batch means against a 0.55% band. Its individual samples remained
inconclusive. No speed claim combines hosts.

| Activity | macos-arm64 | linux-arm64 | linux-x64 |
| --- | ---: | ---: | ---: |
| abi | 0 / 63 / 0 | 0 / 55 / 8 | 1 / 62 / 0 |
| latency | 0 / 15 / 0 | 0 / 15 / 0 | 0 / 15 / 0 |
| programs | 2 / 4 / 6 | 2 / 4 / 6 | 0 / 8 / 4 |
| seven | 0 / 34 / 5 | 8 / 18 / 13 | 7 / 30 / 2 |
| sums | 0 / 3 / 7 | 0 / 0 / 10 | 0 / 6 / 4 |
| range | 0 / 3 / 5 | 0 / 0 / 8 | 0 / 4 / 4 |
| parallel | 0 / 11 / 1 | 0 / 0 / 12 | 0 / 0 / 12 |
| crossover | 21 / 1 / 0 | 24 / 0 / 0 | 24 / 0 / 0 |
| budget | 2 / 0 / 0 | — | — |
| mixed | 0 / 11 / 19 | 4 / 2 / 24 | 0 / 11 / 19 |
| M3-Max | 4 / 2 / 0 | — | — |

The `budget` and physical M3 Max rows are additional Mac checks. See
[thread counts](parallel.md) for the four excluded comparisons.
Each timed native comparison has separate hand-written C and assembly
implementations. The C compiler was Clang with `-O2 -g0 -fwrapv`.
The assembly targets are AArch64 on the two ARM hosts and System V
x86-64 on Linux x64. The programs used the same inputs and expected
output per comparison. There is no timing credit for merely linking a C
caller. The [layouts][report-images.csv] also expose size costs independently.

## Same-ABI addition and local record

[Direct][direct.dart] and [record][record.dart]
each export `int64_t combine(int64_t, int64_t)`. The second creates a
local pair and adds its fields. [Selection][select.dart]
returns the second input if the signed sum is negative. Compare after
64-bit wrap, including `INT64_MAX + 1`. The [language and ABI rules][test-language-readme.md-integers-and-the-c-boundary]
give the complete five-pair table. The
[C control][combine.c] uses a local two-field struct for
the record case. The [ARM][combine.arm64.s] and
[x64][combine.x64.s] controls implement the same calls
independently. Each links the same [caller object][leaf.c]
without LTO. All library objects used position-independent code.

With the same output name and `@rpath/leaf.dylib` on Mac, the direct
and record **libraries** were byte-identical for all nine target and
kind pairs. Each also matched its strict version. The shared callers
have different search paths. Signed selection took 12 instruction bytes
in each normal MIR object. The table separates dartc file size, live
instructions, text padding, remaining file bytes and linked caller size.
All figures are bytes. Neither addition leaf retained program data.
`Other` includes file structure, symbols, alignment outside text and
where applicable dynamic metadata and signatures.

| Target | Kind | File | Instructions | Padding | Other | Caller | C / assembly files |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| macos-arm64 | object | 352 | 8 | 0 | 344 | 33832 | 512 / 368 |
| macos-arm64 | static | 544 | 8 | 0 | 536 | 33832 | 712 / 568 |
| macos-arm64 | shared | 16631 | 8 | 0 | 16623 | 33832 | 16776 / 16776 |
| linux-arm64 | object | 592 | 8 | 0 | 584 | 70768 | 1032 / 520 |
| linux-arm64 | static | 736 | 8 | 0 | 728 | 70768 | 1176 / 664 |
| linux-arm64 | shared | 1808 | 8 | 8 | 1792 | 70776 | 69536 / 69440 |
| linux-x64 | object | 592 | 5 | 0 | 587 | 16248 | 952 / 488 |
| linux-x64 | static | 736 | 5 | 0 | 731 | 16248 | 1096 / 632 |
| linux-x64 | shared | 1808 | 5 | 11 | 1792 | 16256 | 15240 / 15040 |

[Library costs][report-libraries.csv] retain each control's code and file
digests, along with the signed-selection rows. [Matrix costs][report-matrix.csv]
record single generation times and peak RSS separately. For example,
strict direct and record objects took 555 and 477 ms on Mac, 707 and
700 ms on Linux ARM64, and 971 and 984 ms on x64. Single invocations
cannot establish a compiler cost difference.

The short chain starts at `INT64_MAX` with addend 1 for one or 16,384
calls. The 32,000,003-call dependency chain starts at `INT64_MAX − 7`
with addend 3. The batch variant adds 17 to consecutive inputs starting
at `−pivot − 17`, where `pivot = floor(count / 2) − 6`. Four independent
totals feed the final result. The [driver][abi.dart]
computes both signed outcomes and checks them before timing.

On the 32,000,003-call static record chain, hot dartc / C / assembly
medians were 31.806 / 31.873 / 31.924 ms on Mac, 26.304 / 26.279 /
26.327 ms on Linux ARM64, and 43.695 / 43.700 / 43.699 ms on x64.
All three comparisons were inconclusive. The first x64 shared selection
run at 16,384 calls took 11.06% longer than C including launch, beyond
a 9.33% band. [Repetition][latency.dart] covered 1,
16,384 and 262,147 calls. The x64 result became +9.15% within 23.82%.
All 45 repeated cases across the three hosts remained inconclusive.

## The complete library

The [original caller][test-library-caller.c] exercises all seven
exports in [one library][test-library-steps.dart]. Unlike the
isolated leaves, the arithmetic exports share a mutex with the list
operations. The [object entries][report-wrappers.csv] for direct and record
addition were identical at 64 bytes each on AArch64 and 48 on x64,
including save, lock, add, unlock and restore. Each archive member
matched the corresponding object. The byte and relocation checks cover
both MIR settings and both selection modes.

[The seven-export activity][seven.dart] links one original
caller object per kind to each of Dart, [C][seven.c] and
[ARM][seven.arm64.s] or [x64][seven.x64.s]
assembly. Each control takes the same [per-library mutex][gate.c]
on external entry. A call to `list_sum(n)` builds `n` linked nodes in a
fresh checked region, follows the links and releases the region. Only a
scalar sum escapes. `list_sums(n)` computes successive sums for `n` and
`n + 1` under a single entry. These controls match list lifetimes for the
measured inputs. Region allocation and reclamation costs can differ.

The [repeated caller][seven_caller.c] writes `1` before
work. One chain applies 4,000,003 calls, starting seven below the signed
maximum with addend 3. Both 64-bit sums give −9223372036842775807. For
`step` and `call_step` the third sum wraps, selecting 3, and the final
result is 12000003. The 32-bit chain gives −2135483647. The list case
repeats the original 2,000 list calls and one `list_sums(100)` eight
times and prints 10666745608.

In each [linked dartc image][report-selection.csv] the `step` and `call_step`
entries call the same internal function between the two mutex calls.
Its 12 instruction bytes match the verified `select` object on that
host. The optimized C entries use a conditional select or move in
place. The `direct_sum` entry makes two calls in both implementations.
The table records linked addresses for the repeated object and static
callers and for the loaded libraries.
This is a difference in call structure. Its contribution to elapsed
time is unknown.

The [library and caller hashes][report-seven.csv] include all 27 combinations.
The first table gives dartc / C / assembly medians in milliseconds.
The original caller includes launch. The other columns cover marked
work. [All timings][report-native.csv] also include the two selections,
narrowing and each repeated caller with launch.

| Host | Kind | Original | Direct | Record | Lists |
| --- | --- | ---: | ---: | ---: | ---: |
| macos-arm64 | object | 4.646 / 6.814 / 6.933 | 38.246 / 38.109 / 38.584 | 38.360 / 38.394 / 38.231 | 12.813 / 27.560 / 28.116 |
| macos-arm64 | static | 4.056 / 6.066 / 6.095 | 39.559 / 39.216 / 39.575 | 37.889 / 37.541 / 37.949 | 14.212 / 30.955 / 31.681 |
| macos-arm64 | shared | 4.679 / 6.734 / 6.840 | 40.821 / 41.210 / 40.581 | 39.428 / 39.575 / 39.442 | 12.771 / 27.398 / 28.256 |
| linux-arm64 | object | 2.337 / 5.144 / 4.439 | 25.619 / 26.018 / 25.989 | 25.615 / 26.017 / 25.990 | 12.022 / 34.696 / 29.193 |
| linux-arm64 | static | 2.366 / 5.155 / 4.457 | 25.620 / 26.015 / 25.991 | 25.616 / 26.016 / 25.988 | 12.037 / 34.692 / 29.207 |
| linux-arm64 | shared | 2.492 / 5.255 / 4.681 | 26.028 / 27.195 / 27.202 | 26.023 / 27.187 / 27.198 | 12.029 / 34.739 / 30.243 |
| linux-x64 | object | 3.345 / 4.825 / 4.852 | 27.770 / 27.002 / 28.625 | 26.878 / 26.835 / 29.368 | 15.796 / 33.267 / 33.230 |
| linux-x64 | static | 3.391 / 4.814 / 4.844 | 27.747 / 26.973 / 28.642 | 26.830 / 26.785 / 29.332 | 15.564 / 33.281 / 33.265 |
| linux-x64 | shared | 4.073 / 4.851 / 5.552 | 27.248 / 27.430 / 30.021 | 27.293 / 26.013 / 29.657 | 20.454 / 33.172 / 38.365 |

Object bytes in the same order include all seven exports. See the
[full layouts][report-images.csv] for retained data and linked callers.

| Host | Text | File |
| --- | ---: | ---: |
| macos-arm64 | 2480 / 1416 / 460 | 5360 / 3168 / 1488 |
| linux-arm64 | 2464 / 1288 / 460 | 7512 / 4920 / 2896 |
| linux-x64 | 2500 / 1320 / 352 | 5520 / 4264 / 2256 |

The full object is larger than either control on each host. All
eight clear Linux ARM64 losses were in the object and static
`step` and `call_step` chains, including both launch and hot work.
On Neoverse N2, the hot object `call_step` chain took 27.197 ms
against C at 26.610 ms and assembly at 26.032 ms. The +2.21% difference
exceeded the 0.49% band. The same comparison through the shared image
gave +0.05% within a 4.68% band.

All Mac direct and record chains were inconclusive. The hot direct
object call changed by +0.36% across 656 launches per arm. Comparing
16 batch means of 40 new launches gave +0.73% within a 24.62% band.
The five clear Mac gains came from the list work and the original
static caller.

On the Xeon Platinum 8573C, `call_step` lost 22.09% in the hot object
case, 21.76% in the hot static case and 11.22% in the hot shared case.
The object and static callers also lost including launch for both
`step` and `call_step`. Another 12 x64 cases here show a loss in the
first eleven observations or in batch means even though their complete
individual samples are inconclusive.

## The executable and the dynamic loader

Use [sums.dart][test-library-sums.dart] for the executable row.
It adds the triangular sums for lengths 0 through 1999, so the answer is
`1999 × 2000 × 2001 / 6`. The hot version prints `1` before the loop.
The longer input repeats the loop 16 times for 21333328000. A separate
pair uses 1,000 nodes 2,000 or 40,000 times as in
[lists.dart][bench-programs-lists.dart].

One [caller][nodes_caller.c] reserves a checked mapping
for at most 1,999 or 1,000 three-word nodes. The region is reusable
after each list and returned before output. [C][nodes.c],
[ARM][nodes.arm64.s] and [x64][nodes.x64.s]
fill each node, follow the links and check capacity. `sums` checks
before each write. `range` checks the entire request before the first
write. A separate untimed call exercises an empty range, exact fit and
a request for three slots with only two available. The sentinel beyond
the range must survive. [Image and caller hashes][report-sums.csv] bind both
variants to the same Dart images and caller objects on each host.
The controls never need an escaping object or a collection. These
measurements cannot establish the cost of a general allocator.

Times below are dartc / C / assembly medians in milliseconds. The
first column of times includes launch of the original command. Both
long columns cover marked work. The x64 activities used different
EPYC models. Compare arms within each row.

| Host | Check | Original whole | Sums long hot | Lists long hot |
| --- | --- | ---: | ---: | ---: |
| macos-arm64 | sums | 4.353 / 6.396 / 6.298 | 24.637 / 55.344 / 54.764 | 24.032 / 70.719 / 69.079 |
| macos-arm64 | range | 4.347 / 6.298 / 6.284 | 27.199 / 59.689 / 58.398 | 26.424 / 74.108 / 74.989 |
| linux-arm64 | sums | 1.601 / 3.870 / 3.907 | 19.773 / 55.983 / 56.621 | 25.238 / 70.407 / 71.634 |
| linux-arm64 | range | 1.619 / 3.848 / 3.823 | 19.774 / 56.342 / 55.760 | 25.278 / 71.336 / 70.415 |
| linux-x64 | sums | 4.405 / 5.106 / 5.124 | 32.077 / 70.083 / 70.500 | 54.335 / 87.165 / 87.548 |
| linux-x64 | range | 3.464 / 3.995 / 4.310 | 30.465 / 53.179 / 53.757 | 40.673 / 65.843 / 66.567 |

All 16 Linux ARM64 list comparisons beat C. On Mac and x64 some
short cases remained inconclusive even after batching. For example,
the Mac `range` command ran 4,240 times per arm. The dartc median was
30.98% lower, but the trimmed C range still spanned 175.918 ms.
Even the 16 batch means gave a difference of −29.51% within a 77.57%
band. The [individual costs][report-native.csv] keep each view.

For `load-three`, [the launcher][open.c] gives
[loader.c][test-library-loader.c] the path of the shared
library in that arm. The same loader object opens, resolves and calls
the library three times, checking reserved space after unloading.
The whole run prints `5 1333333000`. The hot version buffers that
line until the third close and brackets the work with a marker and
the return code. Its elapsed time includes all three loads and closes.

Each cell gives dartc / C / assembly median milliseconds. Both
AArch64 runs beat C for the original loader and the marked variant.
The x64 differences of −16.37% and −16.91% remained inconclusive.

| Host | Whole | Hot |
| --- | ---: | ---: |
| macos-arm64 | 7.099 / 12.546 / 12.840 | 5.619 / 10.951 / 11.217 |
| linux-arm64 | 4.709 / 12.177 / 10.115 | 4.336 / 11.800 / 9.759 |
| linux-x64 | 10.436 / 12.478 / 14.146 | 9.809 / 11.805 / 13.445 |

## Repeated sums

The [integer][bench-programs-sum.dart] and
[record][bench-programs-record_sum.dart] executables use seed 37 and
print `1504830629`. Whole runs use the original programs. A separate
hot input applies the same four-million-step transform 16,000,003 times
to seed −41. A held-out run uses 64,000,007 transforms and seed
2147483651, producing `849149827`. Seeds 37, −41 and 2147483648 also
exercise the control before timing. One unit is an application of the
entire affine transform. All three implementations can collapse a fixed
trip count modulo 2³¹. [Variable counts](parallel.md) retain genuine loops.

The table gives **dartc / C / assembly** hot medians in milliseconds.
The last column compares each dartc program with its own C control.
16M and 64M denote the exact counts above.

| Host | Count | Integer | Record | Relative to C |
| --- | ---: | ---: | ---: | --- |
| macos-arm64 | 16M | 28.481 / 22.884 / 22.331 | 26.113 / 20.949 / 20.870 | slower |
| linux-arm64 | 16M | 18.980 / 14.257 / 14.260 | 18.986 / 14.251 / 14.241 | slower |
| linux-x64 | 16M | 21.885 / 21.884 / 26.254 | 21.878 / 21.884 / 26.250 | inconclusive |
| macos-arm64 | 64M | 116.475 / 92.502 / 92.356 | 113.945 / 91.049 / 91.516 | inconclusive |
| linux-arm64 | 64M | 80.198 / 60.674 / 60.391 | 80.204 / 60.787 / 60.407 | slower |
| linux-x64 | 64M | 82.834 / 82.856 / 82.857 | 82.794 / 82.818 / 82.813 | inconclusive |
| M3 Max | 64M | 87.266 / 70.033 / 69.967 | 87.285 / 69.783 / 69.737 | slower |

The 16M integer loss was 24.46% on M1 and 33.13% on Neoverse N2.
The corresponding record losses were 24.65% and 33.23%. The longer
Neoverse V3 run also lost 31.90% and 31.71% including launch. AArch64
dartc used a 64-bit multiply and add in the measured return sequence.
The two controls used a 32-bit multiply-add before masking. The
[bound proofs](methods.md#ownership-and-proof-boundaries) establish
equal results. The instruction difference alone cannot attribute the
full cost. The physical M3 Max used macOS 27.3, 14 logical CPUs,
Apple Clang 21.0.0 and Dart 3.14.3 for the measurement driver. It used
the same dartc source, seed, lock, compiler entry and program text as
the M1 run, with a different checkout path. Its quiet run is separate
from the hosted series. Interrupted local scheduling trials were excluded.

## Allocation and mixed calls

- [Programs][programs.dart] pairs the six original sources
  with [history][bench-native-history], [retained lists][bench-native-heap] and
  [short-lived nodes][bench-lists.md]. The list input has 2,000 rounds
  of 1,000 nodes. The held-out series has 40,000 rounds and prints
  `20020000000`. The sieve runs four pairs up to four million. The
  tree program checks counts through depth 16. The marked sieve and
  tree variants accumulate checksums before the first result write.
  The earlier list controls in `programs` and `mixed` assume the fixed
  capacity from the caller. The `sums` and `range` activities above add
  explicit capacity checks. Original whole outputs are checked separately.
  These runs cover the
  measured lifetimes only. They establish no general collector guarantee.
- [Call programs][bench-native-mixed_calls.md] include state, allocating crossings,
  many objects, a local computation and two independent workers. The
  [ownership records][report-mixed.csv] distinguish `run → step`, `run → push`
  and `together → observe` with `mix` also required. The original
  `do … while (false)` forms refuse strict compilation. Removing those
  delimiters produces the separate strict controls. The ordinary and
  strict `many` and `local` programs match in both source and image,
  so the existing benchmark times each once.
- The measured mixed builds checked named symbols, imports and text.
  Rebuilding each with the benchmark entry name `program.dart` gave
  the same measured text and a byte match between the checked API and
  CLI at that path. Across scratch paths the full mixed image hashes
  differed in all 60 observations. Rebuilding under a different source
  name also changed text. The CSV records both comparisons. The 108 pure
  SSA image hashes matched. Recreated C and assembly file and text
  lengths matched their timed counterparts. The timer recorded lengths
  for those controls, so their full-file identity is unverified.

[report-native.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/native.csv
[report-decisions.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/decisions.csv
[report-images.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/images.csv
[direct.dart]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/direct.dart
[record.dart]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/record.dart
[select.dart]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/select.dart
[test-language-readme.md-integers-and-the-c-boundary]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/test/language/README.md#integers-and-the-c-boundary
[combine.c]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/combine.c
[combine.arm64.s]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/combine.arm64.S
[combine.x64.s]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/combine.x64.S
[leaf.c]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/leaf.c
[report-libraries.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/libraries.csv
[report-matrix.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/matrix.csv
[abi.dart]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/abi.dart
[latency.dart]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/latency.dart
[test-library-caller.c]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/test/library/caller.c
[test-library-steps.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/test/library/steps.dart
[report-wrappers.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/wrappers.csv
[seven.dart]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/seven.dart
[seven.c]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/seven.c
[seven.arm64.s]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/seven.arm64.S
[seven.x64.s]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/seven.x64.S
[gate.c]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/gate.c
[seven_caller.c]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/seven_caller.c
[report-selection.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/selection.csv
[report-seven.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/seven.csv
[test-library-sums.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/test/library/sums.dart
[bench-programs-lists.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/programs/lists.dart
[nodes_caller.c]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/nodes_caller.c
[nodes.c]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/nodes.c
[nodes.arm64.s]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/nodes.arm64.S
[nodes.x64.s]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/nodes.x64.S
[report-sums.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/sums.csv
[open.c]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/open.c
[test-library-loader.c]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/test/library/loader.c
[bench-programs-sum.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/programs/sum.dart
[bench-programs-record_sum.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/programs/record_sum.dart
[programs.dart]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/programs.dart
[bench-native-history]: https://github.com/medz/dartc/tree/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/native/history
[bench-native-heap]: https://github.com/medz/dartc/tree/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/native/heap
[bench-lists.md]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/lists.md
[bench-native-mixed_calls.md]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/native/mixed_calls.md
[report-mixed.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/mixed.csv
