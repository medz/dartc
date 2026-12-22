# Linux mixed builds

[Rollout #273](https://github.com/medz/dartc/issues/273) compares
`8aa578012f75fef504418eb6378e5e5562ade140` with this change. Both revisions
were built from source with the same macOS ARM64 v0.6.2 seed. The Linux
executables ran in a Linux VM on Apple Silicon with glibc 2.41. ARM64 ran
directly in the VM. x64 ran through Rosetta, so those times include
translation and cannot predict native x64 speed.

## Reproduce the comparison

Run `dart pub get` and `dart run patchwork apply analyzer` in each revision.
Set `seed` to the extracted macOS ARM64 compiler in both checkouts.
The SHA-256 of the v0.6.2 release archive was
`bf41fc639220bcfe68962527370f217e227e0add03bea62391cd743e3674172c`.

Create `count.dart` in each checkout with the following contents.

```dart
int step(int x, int y) {
  final z = x + y;
  return z < 0 ? y : z;
}

void main(List<String> args) => print(step(args.length, -1));
```

```sh
mkdir -p build
"$seed" tool/build.dart -o build/dartc-build
build/dartc-build --checkout="$PWD" --with="$seed" build/dartc
for target in linux-arm64 linux-x64; do
  dir=build/$target
  mkdir -p "$dir"
  build/dartc count.dart --target="$target" --report-backend -o "$dir/count"
  build/dartc test/library/steps.dart --target="$target" --kind=object \
    --header="$dir/steps.h" -o "$dir/steps.o"
done
```

Rebuild the frozen revision above for the original startup and compiler.
With the current CLI, add `--only-ssa` to the executable command to reject
any fallback.

The first controls on each target were the C caller of
[`step`](../test/library/steps.dart) and `count.dart`.
The latter printed `-1` and `2` with zero and three arguments.
The old Linux compiler refused every strict SSA executable with
`SSA executables require macOS ARM64`. The new one builds `count`, `lists`
and `kept` in strict mode. Refusals now point to the unsupported source,
including the nullable local at [objects.dart](https://github.com/medz/dartc/blob/9b2cd887/test/crossing/objects.dart#L67)
and the loops in `sieve` and `trees`. The tables use the default fallback
where strict SSA refused.

## Workloads

- `step` links the Dart object with a C loop starting at `int64_t x = 1`.
  It runs `x = step(x, (i & 7) - 4)` for `0 <= i < 1000003` and prints x.
  `combined` links [features.c](../test/library/features.c) with its static
  archive. An exported function awaits a generic callback, catches a thrown
  integer and writes 13 through a pointer. `batch` runs the C host in
  [isolate_batch](../example/isolate_batch). All three used GCC 14.4 with
  `-O2 -lm -pthread`.
- `count` and `features` run with six arguments. The latter replaces the C
  entry of [features.dart](../test/library/features.dart) with an async
  main, uses `args.length + 3` for delta and prints the result. `objects`
  runs the mixed object fixture unchanged. `many` changes its loop from
  20,000 to 2,000,000 iterations to isolate call costs from startup.
- The six [benchmark programs](programs) use their declared inputs.
  `sum` and `record_sum` take 37. These two, `trees`, `sieve` and both
  applications below reported legacy ownership.
- Markdown 7.3.1 renders dart_style 3.1.14's CHANGELOG.md with
  `--extension-set GitHubWeb`. The dart_style CLI formats the sorted
  `.dart` files in a copy of its lib directory with
  `--output=show --summary=none --language-version=3.14`.
- `dartc` is each revision's standalone compiler cross-built with `--symbols`.
  It compiles `count.dart` inside Linux. Its output ran with three arguments
  after every trial. Only compilation is timed. Like `features` and
  `objects`, the new compiler reported mixed ownership.

## Measurements

Each of 11 rounds ran the baseline, the candidate, then the baseline
twice as a control. A C parent timed fork through wait4 with CLOCK_MONOTONIC
and took peak RSS from ru_maxrss. Every process exited successfully and
stdout matched byte for byte. Figures are medians, with median absolute
deviation in parentheses. The control column gives the second baseline
time relative to the first in the control pair. Single byte or RSS entries
mean both values were equal. The first three rows measure linked callers.

### Linux ARM64

| Program | File bytes | .text bytes | Time in ms (MAD) | Peak KiB | Control |
| --- | ---: | ---: | ---: | ---: | ---: |
| step | 70640 → 70456 | 992 → 444 | 9.422 (0.050) → 1.177 (0.034) | 1316 → 1312 | +0.1% |
| combined | 274880 | 148216 → 148228 | 0.418 (0.040) → 0.390 (0.016) | 1596 | -1.4% |
| batch | 472848 | 272848 | 0.758 (0.073) → 0.674 (0.024) | 1968 | -3.0% |
| count | 101392 → 3016 | 68188 → 616 | 0.837 (0.075) → 0.537 (0.044) | 1592 → 924 | +7.3% |
| features | 237184 → 237216 | 150004 → 150020 | 0.923 (0.121) → 0.799 (0.018) | 1708 | +7.4% |
| kept | 81040 → 5952 | 54252 → 3024 | 149.518 (3.159) → 63.520 (0.595) | 14508 → 19436 | -2.3% |
| lists | 80448 → 5312 | 53868 → 2560 | 28.458 (0.327) → 7.706 (0.076) | 6180 → 2980 | -0.4% |
| trees | 81056 | 54316 | 53.680 (1.208) → 54.738 (0.953) | 34836 → 34840 | -1.3% |
| sieve | 83984 | 55692 | 329.194 (19.446) → 348.626 (31.148) | 36776 → 36780 | +2.1% |
| sum | 127216 | 78252 | 15.299 (0.230) → 15.133 (0.144) | 1612 → 1616 | -1.2% |
| record_sum | 128960 | 79660 | 27.495 (0.857) → 27.847 (1.349) | 6228 | +5.6% |
| markdown | 1249792 | 497424 | 49.377 (0.507) → 49.923 (2.073) | 14304 → 14296 | +1.2% |
| format | 4120336 | 2700148 | 132.306 (2.442) → 130.848 (2.655) | 25076 | -2.2% |
| objects | 82080 → 81984 | 54636 → 54524 | 1.458 (0.084) → 1.523 (0.031) | 3488 → 3492 | +4.4% |
| many | 82080 → 82000 | 54636 → 54540 | 30.575 (0.182) → 40.952 (0.226) | 6420 → 6440 | -0.1% |
| dartc | 19448704 → 19490448 | 10720620 → 10749996 | 814.006 (7.294) → 475.527 (6.156) | 238568 → 177460 | +1.8% |

### Linux x64 (Rosetta)

| Program | File bytes | .text bytes | Time in ms (MAD) | Peak KiB | Control |
| --- | ---: | ---: | ---: | ---: | ---: |
| step | 15944 → 15752 | 897 → 348 | 24.717 (1.495) → 11.086 (0.475) | 4852 | -2.6% |
| combined | 248888 | 157185 → 157216 | 15.800 (0.633) → 15.855 (0.682) | 5296 | +4.3% |
| batch | 442776 | 292339 | 26.207 (0.976) → 26.373 (1.223) | 5740 | +3.6% |
| count | 108704 → 3000 | 72616 → 608 | 13.309 (0.894) → 9.169 (0.405) | 5040 → 4604 | +0.2% |
| features | 255744 → 255776 | 158136 → 158152 | 17.001 (0.589) → 16.707 (0.660) | 5384 | +0.5% |
| kept | 86464 → 6848 | 57352 → 4032 | 159.253 (11.829) → 90.309 (0.648) | 18200 → 20176 | +0.3% |
| lists | 85824 → 6256 | 56936 → 3552 | 45.150 (1.888) → 14.912 (0.573) | 9892 → 4608 | -1.2% |
| trees | 86672 | 57640 | 80.987 (2.479) → 82.425 (2.842) | 38536 | -1.3% |
| sieve | 89312 → 89296 | 58536 → 58520 | 311.836 (50.078) → 383.051 (71.426) | 40444 | -5.5% |
| sum | 139456 → 139440 | 83208 → 83192 | 32.996 (0.804) → 33.515 (0.975) | 5084 | -4.4% |
| record_sum | 141360 → 141344 | 84744 → 84728 | 57.806 (2.029) → 59.453 (1.349) | 9804 | 0.0% |
| markdown | 1305104 → 1305088 | 538965 → 538949 | 116.307 (5.100) → 117.770 (5.711) | 20464 | 0.0% |
| format | 4389728 → 4389712 | 2917629 → 2917613 | 337.667 (7.948) → 341.872 (21.123) | 36252 → 36296 | -4.2% |
| objects | 87760 → 87712 | 57896 → 57784 | 13.407 (0.312) → 13.809 (0.687) | 7072 | +4.4% |
| many | 87760 → 87712 | 57896 → 57784 | 54.960 (2.770) → 71.882 (2.448) | 10012 → 10016 | -1.8% |
| dartc | 20599424 → 20644672 | 11670605 → 11701997 | 2055.896 (96.609) → 1270.098 (88.357) | 281928 → 210376 | +0.3% |

### What changed

- `kept` takes less time and increases peak RSS by 4,928 KiB on ARM64 and
  1,976 KiB on x64. `lists` uses less of both. The mixed `features`
  executable grows by 32 bytes on each target. The Linux compiler itself
  grows by 41,744 and 45,248 bytes respectively. Compiling the small
  `count` input also changes its backend, so the compiler row measures
  the full compilation path for that input.
- The `many` regression is repeatable. The baseline inlines across the
  loop. The mixed caller calls separately compiled `area`, `side`,
  `larger` and `second`. Counting just the definitions copied by an
  ordinary inlining removed another call inside `area`. In a separate
  21-pair run with symbols, that reduced 51.884 to 40.251 ms on ARM64
  and 85.204 to 69.076 ms on x64. The outer calls still cost about 34%
  and 31% over the frozen revision in the table. The comparison with
  the earlier inlining boundary is tracked in [#285](https://github.com/medz/dartc/issues/285).
- `sieve` and `trees` looked slower in both tables. In 31 more pairs
  reversing run order each round, `sieve` took 258.600 (46.561) →
  218.758 (26.257) ms on ARM64 and 232.224 (12.611) → 237.341 (18.105)
  ms on x64. The differences for `trees` were 1.0% and 0.4%. These
  differences are within the spread. The application measurements also
  give no clear evidence of a speed change.
- On macOS ARM64, 10 of the original 11 executables matched byte for
  byte. `objects` stayed at 98,905 bytes with 54,396 → 54,352 bytes of
  text. Its 11-run median was 2.531 (0.411) → 2.435 (0.340) ms at
  3,712 KiB. The extended `many` took 52.988 (0.422) → 40.567 (0.542)
  ms at 6,624 KiB, with 98,902 file bytes and 54,400 → 54,356 text
  bytes. The control changed by 1.1% on `many`. macOS timings used
  posix_spawn through wait4.
- Separately, `tool/build.dart` on macOS ARM64 reported 43.6 → 47.9 s
  and 16,729,878 → 16,762,710 bytes. These are individual builds.

### C reference

The reference was `long step(long x, long y) { long z = x + y; return z < 0 ? y : z; }`
compiled separately with Clang `-O2 -fwrapv` for aarch64-linux-gnu and
x86_64-linux-gnu and linked with the same C loop. The function alone
was 16 bytes on ARM64 and 11 on x64. dartc emitted 12 on each. The
linked C callers were 70,560 / 404 file / text bytes on ARM64 and
15,784 / 331 on x64. They ran in 1.126 (0.031) ms at 1,244 KiB and
10.858 (0.652) ms at 4,596 KiB. Dart's two-export `steps.o` went from
1,952 / 592 to 768 / 56 bytes on ARM64 and 1,856 / 577 to 752 / 36
on x64.

## Checks after switching the default

Both targets ran the object, static archive and shared-library callers
(`5 1 -2147483648`), the serialized binding (`11 15`), a double, six
integer arguments and a record return (`1.50 -1 28`), and the two isolate
batches (`65 66 0`, `0 90 81`). Shared libraries still use the existing
compiler. A seventh word argument compiled in strict mode on ARM64.
On x64 it fell back by default and strict mode diagnosed the function.

Ownership checks required all four mixed object readers even with
optimizations disabled. A separate check required `step` in the native
callback archive. The object program printed 616686296. Forced collection
ran both collection fixtures in strict SSA mode and printed 55692097
and 4614300. At the time of the rollout, we also ran the object and async
programs with the existing compiler alone. Both paths used the same Linux
entry and recursive mutex. These tests
cover the shared versions after removing the duplicates from `src/`.
A write to /dev/full produced a diagnostic and exit status 1.
