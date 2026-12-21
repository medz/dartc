# Reproducing the native baseline

[Outcomes](README.md) · [Performance](results.md) · [Compiler build](self.md)

## Fixed inputs

All timed GitHub jobs used the same clean [1d1636be tree](https://github.com/medz/dartc/tree/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197).
They ran outside the normal CI suite. A second checkout supplied only
scratch inputs and commands under `build/`. Nothing from it changed
the compiler, tests, answer files or existing benchmark tools.

| Input | Git object or SHA-256 |
| --- | --- |
| dartc | `1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197` |
| Tree | `5e030b9d101001b87228c2665f2892d896f8da4c` |
| `pub` | `79a552d759aae79ecfb1ba441e82e7edcefc87fd` |
| Dart 3.14 language | `6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b` |
| Public `std` | `ca8d87ebda0b7e90c61ad98346f87fd38abcedcf` |
| co19 pin | `cc7dba79dcc0d4fd08b18def0bbb43c7de7f6003` |
| `pubspec.lock` after resolution | `ec97898b138a28d85a282379e31178b0731d6d3d20b3c3746aa30237e50248b7` |
| Analyzer 14.7.0 patch | `bf1233d2001c1638663e40895971dfa934505a0aff1f29db7c39f95ba7f4f276` |
| Compiler entry `main.dart` | `2980855bdc235b0083671575794302f61283164d1a05c6799e812decf1a93de1` |

Use the native CPU for each target. The hosted machines were virtual
guests running their own instruction set, with three logical CPUs on
macOS and four on Linux. Linux CPU models varied between jobs. Join
[hosts.csv](hosts.csv) on `host` and `suite` before comparing. It gives
each runner's CPU, OS, Clang, SDK, driver, compiler, setup costs, job,
source commit, original artifact number and digest. `prepare.log` also
records system limits, the C toolchain and the resolved inputs. The
supplementary physical M3 Max run is separate.

## Commands and raw data

Each first link opens the native activity. Each second link gives the
complete shell commands at that activity's controller commit, including
the checked [0.6.2 seed](https://github.com/medz/dartc/releases/tag/v0.6.2).
For the source of any scratch command open `.github/issue-246/` in the
same commit. The product revision stays fixed throughout.

| Activity | Commands | Scope |
| --- | --- | --- |
| [matrix](https://github.com/medz/dartc/actions/runs/50626973092) | [afa295bd](https://github.com/medz/dartc/blob/afa295bd5578054c986e8302b20803d9552635de/.github/workflows/issue-246.yml) | Current native tests, generation, C and C++ links, loader, API |
| [applications](https://github.com/medz/dartc/actions/runs/50627322255) | [b0a73762](https://github.com/medz/dartc/blob/b0a7376230372f7a48f847af4f1ad532baa40070/.github/workflows/issue-246.yml) | Nine identical sources, fresh and warmed compilers, applications |
| [abi](https://github.com/medz/dartc/actions/runs/50627764303) | [7ffa60d8](https://github.com/medz/dartc/blob/7ffa60d86fab3b2f84389748d8415c16c0272101/.github/workflows/issue-246.yml) | Same exported signature, all three library forms |
| [seven](https://github.com/medz/dartc/actions/runs/50639049771) | [d24790db](https://github.com/medz/dartc/blob/d24790dbf7f7d2f25f9f3e2c266b0c76362e150b/.github/workflows/issue-246.yml) | Seven exports in one library, original and repeated callers |
| [sums](https://github.com/medz/dartc/actions/runs/50641093999) | [66e6f69a](https://github.com/medz/dartc/blob/66e6f69aa3dd66cc205aef4d59d34922b1f6b80a/.github/workflows/issue-246.yml) | Exact list command, loader, bounded regions and SDK pair |
| [Linux repeat](https://github.com/medz/dartc/actions/runs/50641504479) | [108957d6](https://github.com/medz/dartc/blob/108957d61bb629dc8c466dc6e2165ff42c26542d/.github/workflows/issue-246.yml) | Complete Linux seven and sums jobs with dynamic symbol inspection |
| [range](https://github.com/medz/dartc/actions/runs/50641879697) | [8c950791](https://github.com/medz/dartc/blob/8c95079106d8f133f20548ef1490724972584d97/.github/workflows/issue-246.yml) | Same callers and counts with a single capacity check per list |
| [programs](https://github.com/medz/dartc/actions/runs/50629068190) | [06bfb2f2](https://github.com/medz/dartc/blob/06bfb2f21d4611ac0d408ffa24c41d6694df781c/.github/workflows/issue-246.yml) | Six whole programs and marked hot variants |
| [parallel](https://github.com/medz/dartc/actions/runs/50628122207) | [5ebf0e36](https://github.com/medz/dartc/blob/5ebf0e36f247f492b1c68a1b3b1a316631e56e33/.github/workflows/issue-246.yml) | Serial controls and independent calls |
| [crossover](https://github.com/medz/dartc/actions/runs/50629981639) | [5c63c511](https://github.com/medz/dartc/blob/5c63c51173f5eeeba1253dee0d9146fa8952f47a/.github/workflows/issue-246.yml) | Two trip distributions, 160 and 1600 repetitions |
| [mixed](https://github.com/medz/dartc/actions/runs/50630461795) | [48e708b2](https://github.com/medz/dartc/blob/48e708b2ee196c751e48b838b379393f8c376908/.github/workflows/issue-246.yml) | Mixed boundaries, extended recurrence, startup |
| [crossing](https://github.com/medz/dartc/actions/runs/50635386929) | [dd63b0f5](https://github.com/medz/dartc/blob/dd63b0f591a53f782e8e4e0d92328083c12c2e4b/.github/workflows/issue-246.yml) | Named bodies at benchmark entry paths and fresh builds |
| [latency](https://github.com/medz/dartc/actions/runs/50634644895) | [98089a89](https://github.com/medz/dartc/blob/98089a895604e0bb7665a8bc91301424b1ebfcfb/.github/workflows/issue-246.yml) | Repeated shared calls, worker sweep and SDK pairs |
| [self](https://github.com/medz/dartc/actions/runs/50626097093) | [f0ddf774](https://github.com/medz/dartc/blob/f0ddf774bc7ea619684792586b51fa9cbece490c/.github/workflows/issue-246.yml) | Compiler startup and self-build with symbols |
| [ordinary](https://github.com/medz/dartc/actions/runs/50633621381) | [fe050b62](https://github.com/medz/dartc/blob/fe050b62e930aa787899101473a4dc0046aa63e7/.github/workflows/issue-246.yml) | Ordinary self-build, Linux ARM64 only |
| [budget](https://github.com/medz/dartc/actions/runs/50637104434) | [4f224b0e](https://github.com/medz/dartc/blob/4f224b0e9d1ff9fb5ae2a347ae7bff4e22af378d/.github/workflows/issue-246.yml) | Independent Mac checks bracketing the worker counts |
| [identity](https://github.com/medz/dartc/actions/runs/50634245002/attempts/1) | [1fa11992](https://github.com/medz/dartc/blob/1fa11992f3c140f69caf3ce46f9acb383b6d92c5/.github/workflows/issue-246.yml) | Independent reconstruction and application owners |
| [relink](https://github.com/medz/dartc/actions/runs/50644025916/attempts/1) | [1d827be6](https://github.com/medz/dartc/blob/1d827be637a7cb1541195dc606dfd9fbea444735/.github/workflows/issue-246.yml) | Rebuild the seven exports, list variants, loader and repeated callers |

The [first Linux jobs][report-interrupted-failures.txt]
in `seven` and `sums` stopped when the inspection command `nm -g` found no regular table in the shared ELF.
The default and strict C and C++ callers and explicit loader had already
passed. The [Linux repeat](https://github.com/medz/dartc/actions/runs/50641504479)
used `nm -D -g --defined-only`, checked all seven definitions, then
completed each full job. Use the completed Mac jobs and these Linux
jobs. [Interrupted observations][report-interrupted-native.csv]
retain the 68 earlier timing cases separately, with their [own hosts][report-interrupted-hosts.csv]
and [benchmark records][report-interrupted-receipts.md].
The [68 outcomes][report-interrupted-decisions.csv] include
18 losses, 32 inconclusive results and 18 faster comparisons. For
instance, the object `call_step` chain lost 17.72% on EPYC 7763 and
2.23% on Neoverse N2 in the hot runs. These four incomplete jobs
supply no additional acceptance credit.

In a fresh clone for each activity, set `controller` to the full commit
from the second column and use Dart 3.14.0. The following illustrates
the ABI run. Run the bootstrap step from the linked workflow to select and
validate the correct native seed, set up `build/clock` and create the two
compiler stages. The shell below spells out the build portion once
`build/seed/dartc` is extracted.

```sh
git checkout --detach 1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197
git fetch origin "$controller"
git submodule update --init third_party/language
mkdir -p build/control build/results
git archive "$controller":.github/issue-246 | tar -xf - -C build/control
dart pub get
dart run patchwork apply analyzer
clang -O2 -g0 bench/native/heap_calls/clock.c -o build/clock
build/clock build/seed/dartc tool/build.dart -o build/dartc-build
build/clock build/dartc-build --checkout="$PWD" --with="$PWD/build/seed/dartc" | tee build/results/build.txt
export DARTC_BENCH_LOG="$PWD/build/results/abi.jsonl"
dart run build/control/abi.dart | tee build/results/abi.log
```

### Two starting points for the remaining losses

Use the setup above in a clean fixed checkout for each example. For
[the AArch64 recurrence](results.md#repeated-sums) in
[#285](https://github.com/medz/dartc/issues/285), select the `mixed`
controller. The following builds ordinary and strict variants of the
repeated integer and record sums and their two independent controls.
Each marked run must print `1` and `849149827` on separate lines.

```sh
set -e
dart run build/control/recheck.dart check
for program in sum-long record_sum-long
do
  for arm in strict c assembly
  do
    "build/results/$program/$arm" 2147483651 64000007
  done
done
```

To time those cases, omit `check` and keep the activity's
`DARTC_BENCH_LOG` and output capture. For [the worker crossover](parallel.md#mixed-boundary-and-strict-control)
in [#392](https://github.com/medz/dartc/issues/392), use the `latency`
setup including `build/observe`. Both compiler arguments name the
fixed binary. Filter [the policy comparisons][report-schedule.csv] on
`strict-524288-524289-auto` and `strict-8388608-8388609-auto` to see
the slower and faster Linux cases.

```sh
export DARTC_BENCH_LOG="$PWD/build/results/crossover.jsonl"
dart run bench/mixed_calls.dart "$(git rev-parse HEAD)" "$PWD/build/dartc" "$PWD/build/dartc" crossover
```

### Recalculate from the logs

The [evidence commit][evidence] preserves the activity sources,
[original logs][raw.tar.xz], SHA-256 list, proof inputs,
tables and analysis commands. It keeps the tests and timing code outside
the product. The physical run's public paths use `/object/fixed` for
the checkout. In a clean checkout of the fixed revision with the same
dependencies and patch, run the following from the repository root.

```sh
set -e
evidence=3bce8bba03473cc9cbb926de28f36926f68cb36d
git fetch origin "$evidence"
D=build/issue-246
mkdir -p "$D"
git archive "$evidence":.github/issue-246 | tar -xf - -C "$D"
(cd "$D" && shasum -a 256 -c packets.sha256)
tar -xf "$D/raw.tar.xz" -C "$D"
dart run "$D/analyze/records.dart"
```

This verifies the saved files and recomputes 14 numerical reports,
including the original benchmark blocks. The command checks their
hashes against the published results. It works after the runner
artifacts expire. It makes no fresh assertions about binary contents.

### Recheck the saved instructions

The [binary inputs][bindings.tar.xz] contain the 156 SSA
images from the matrix and the headers, object members and linked callers.
The packet also holds the Dart and C callers or library images used
to check [selection][report-selection.csv] and the images used for the longer
affine sums, including the eight from the physical M3 Max. The checker
reads the files without launching them. Use a Mac with LLVM's `llvm-objdump`
and Lean 4.24.0. Continue in the same shell.

```sh
A=build/issue-246/analyze
P=build/issue-246/proof
tool=$(xcrun --find llvm-objdump)
tar -xf "$D/bindings.tar.xz" -C "$D"
dart run "$A/bindings.dart" "$tool"
lean "$P/Calls.lean"
dart run "$P/bind.dart" "$D/raw/matrix" "$tool" "$P"
lean "$P/Bound.lean"
lean "$P/Witnesses.lean"
if lean "$P/Negative.lean" > "$P/negative.log" 2>&1
then
  exit 1
fi
test "$(grep -c 'error: unsolved goals' "$P/negative.log")" -eq 9
dart run "$P/bind_fold.dart" "$D" "$tool"
lean "$P/Actual.lean"
lean "$P/Squares.lean"
lean "$P/Nodes.lean"
```

### Recheck all products offline

The [archive list][archives.tsv] records the Actions ZIP
IDs, SHA-256 digests and destination paths. All 51 original ZIPs were
verified and independently extracted. GitHub no longer served the six
original `identity` and `relink` uploads after those activities were
run again. The [remaining files][members.tar.xz] together
with the first two packets reconstruct all 6,680 file contents from
the original runs. The three packets omit ZIP framing and timestamps.

Continue after extracting the first two packets. The commands below
check both index digests and every saved file against the original
extraction. Each available ZIP must also match its original digest.
Later uploads, including checks of the PR head, always require matching
ZIPs because they are outside the original index.

```sh
tar -xf "$D/members.tar.xz" -C "$D"
export DARTC_BASELINE_FILES=members
dart run "$A/hosts.dart" complete
dart run "$A/matrix.dart"
dart run "$A/wrappers.dart" "$tool"
dart run "$A/seven.dart" "$tool"
dart run "$A/sums.dart" "$tool"
dart run "$A/interrupted.dart" "$tool"
dart run "$A/self.dart" complete
dart run "$A/ordinary.dart"
dart run "$A/report.dart" complete
dart run "$A/mixed.dart" "$tool"
dart run "$A/identity.dart" "$tool" 1 1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197
dart run "$A/relink.dart" "$tool" 1 1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197
```

A fresh native run uses the corresponding controller checkout.
Toolchain or path differences may prevent byte matches.

## Comparing costs

- [compare.dart][bench-compare.dart] and [measurements.dart][bench-measurements.dart]
  alternate the order, rotating the starting arm after each forward and
  reverse pair. The four arms are optimized C, dartc, hand-written assembly
  and a copy of C. The serial comparison uses serial, enabled and a copy
  of serial. The two compiler commands use the same source with dartc as
  the repeated control. Each run checks the output and exit.
- [clock.c][bench-native-heap_calls-clock.c] measures a fresh process. A hot sample
  measures from completion of the `1` marker write to the start of the
  first result write in the child via [hot.c][bench-native-heap_calls-hot.c].
  CPU, faults and peak RSS still cover the process. Hot elapsed time
  includes work such as formatting that precedes the result write.
  Program times exclude compilation. A single call gets a launch time
  only. Numeric columns use nanoseconds for elapsed time, microseconds
  for CPU, bytes for RSS and size, and work units per second for rates.
- The short ABI cases have 11 rounds after a warm-up, followed by an
  independent 88-round shared-library series. The normal reference tool
  runs 16 rounds. `first11` is the first eleven of that rotation.
  `initial` uses all sixteen. On an inconclusive result the tool adds
  sixteen batches of a multiple of eight launches, sized from 1.2 seconds
  and the fastest initial arm. `batch×N` reports batch means. `all` keeps
  all individual launches. These are overlapping views of one workload.
- The center is the median. Spread drops one observation at each end
  and subtracts the new minimum from the new maximum. Peak RSS takes
  the maximum. A difference must exceed the absolute A/A median drift
  plus twice the largest spread of the two compared arms and A/A.
  The sign in `change_pct` is dartc relative to C, or enabled relative
  to serial. Positive means slower. The band is descriptive. A value
  inside it remains inconclusive. No average across CPUs or workloads
  supplies a pass.
- [Per-arm costs][report-details.csv] include CPU, faults and
  rates. [Benchmark records][report-receipts.md] are the
  original `dartc-benchmark` blocks. Both revision fields identify
  the fixed build. They measure a baseline, with no candidate compiler
  change. [File layouts][report-images.csv] split main text, other executable
  sections, constants and retained data, residual bytes including headers,
  symbols and alignment, and zero fill. [Library layouts][report-libraries.csv]
  also separate the exported instructions from text padding. The C
  caller, compiler distribution and library are counted independently.

## Ownership and proof boundaries

For each native library the [contract][test-support-compile.dart]
names the required bodies before comparing to the CLI. The independent
[rebuild][report-identity-1.csv] compared 329 files per host
including the compiler, 152 matrix products, nine applications and five
mixed callers. The 34 whole-file differences among 987 comparisons were
confined to six macOS control archive member dates and 28 Linux ARM64
temporary object suffixes in hand-written controls. The scripts check
these byte differences, preserving both hashes. A [second check][report-relink-1.csv]
rebuilds the remaining list, loader and seven-export inputs with the
same compiler, commands, source digests and calls. Of 468 comparisons,
450 matched exactly. Two control archives differed only by member
timestamps on Mac and 16 controls by temporary object suffixes on
Linux ARM64.

[Leaf.lean][proof-leaf.lean] models the actual return paths
of the three `combine` bodies. The binder checks the declared signature,
owner, symbol, section contents and relocation constraints in each of 108
Dart library outputs. The proof uses the incoming ABI arguments, a valid
return address, and an unchanged frame for memory and preserved registers.
It treats flags and scratch registers according to the decoded operations.
Replacing an input, result or signed decision gives nine rejected proof
obligations and explicit counterexamples.

[Gate.lean][proof-gate.lean] covers the two sum wrappers in
the seven-export objects. [The binder][analyze-wrappers.dart]
checks both headers, the archive member, equal entry bytes and the
relocations for the same gate, lock and unlock. On valid ABI entry it
assumes the linker resolves those relocations and both services return
with the private stack and saved registers intact. The model leaves
public memory effects and volatile clobbers to the services. It checks
the wrapped sum, service order, stack alignment, return address and
restored registers. Reading X1 or RSI after a call that clears it
produces 3 instead of 7 on inputs 3 and 4 in the mutated bodies.
The proof covers neither lock progress nor shared-library loading.

[Fold.lean][proof-fold.lean]
derives the affine recurrence modulo 2³¹, checks the fixed-count result
against the observed Dart, C and assembly sequences in 24 images and
shows why dropping the bias or mask changes the answer. These are local
models of the observed instructions. They leave the rest of each
executable, ABI implementation and compiler outside the proof.
[Squares.lean][proof-squares.lean] establishes the sum of
squares by induction and its 64-bit wrap for repeated pairs. It checks
the split divisions used in assembly on all eight measured counts.
All 240 observed crossover and budget outputs agree with those checks.

[Nodes.lean][proof-nodes.lean] derives the two list sums
and proves that checking each available slot and checking the whole
range admit the same nonnegative counts. The initial bound in assembly
prevents the three-word product from wrapping. A counterexample shows
how a missing bound would admit a request larger than the entire region.
These are arithmetic and capacity results. No allocator or collector
proof follows from them.

[PR 401](https://github.com/medz/dartc/pull/401) retired the earlier
proof driver. There is no compiler-wide proof or performance conclusion
from these lemmas.

[report-interrupted-failures.txt]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/interrupted/failures.txt
[report-interrupted-native.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/interrupted/native.csv
[report-interrupted-hosts.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/interrupted/hosts.csv
[report-interrupted-receipts.md]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/interrupted/receipts.md
[report-interrupted-decisions.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/interrupted/decisions.csv
[report-schedule.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/schedule.csv
[evidence]: https://github.com/medz/dartc/tree/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246
[raw.tar.xz]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/raw.tar.xz
[bindings.tar.xz]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/bindings.tar.xz
[report-selection.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/selection.csv
[archives.tsv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/archives.tsv
[members.tar.xz]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/members.tar.xz
[bench-compare.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/compare.dart
[bench-measurements.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/measurements.dart
[bench-native-heap_calls-clock.c]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/native/heap_calls/clock.c
[bench-native-heap_calls-hot.c]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/native/heap_calls/hot.c
[report-details.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/details.csv
[report-receipts.md]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/receipts.md
[report-images.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/images.csv
[report-libraries.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/libraries.csv
[test-support-compile.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/test/support/compile.dart
[report-identity-1.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/identity-1.csv
[report-relink-1.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/relink-1.csv
[proof-leaf.lean]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/proof/Leaf.lean
[proof-gate.lean]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/proof/Gate.lean
[analyze-wrappers.dart]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/analyze/wrappers.dart
[proof-fold.lean]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/proof/Fold.lean
[proof-squares.lean]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/proof/Squares.lean
[proof-nodes.lean]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/proof/Nodes.lean
