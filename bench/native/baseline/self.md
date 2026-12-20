# The compiler building itself

[Fixed inputs and commands](methods.md) · [Current samples][report-self.csv] · [Historical rounds][historical.json]

## Who built what

The verified native dartc 0.6.2 executable compiled
[tool/build.dart][tool-build.dart] into `build/dartc-build` on
each host. The driver wrote the same 1,502,412-byte
`.dart_tool/dartc/<entry SHA-256>/main.dart` in all three checkouts.
The seed compiled that entry once. The resulting compiler then compiled
the entry with `--parallel`. The result is `build/dartc`. Using that binary
as the seed a second time produced `build/current` with the same file
digest. [Host records](hosts.csv) preserve individual driver and compiler
hashes and costs. The following times come from the `self` jobs only.

| Target | Driver compilation s | Entry by seed s | Entry by first compiler s | Same-compiler rebuild s | Rebuild incl. driver s | Peak B | Final compiler B |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| macos-arm64 | 21.834 | 87.7 | 33.4 | 51.8 | 53.565 | 1402454016 | 15597190 |
| linux-arm64 | 26.422 | 104.0 | 48.8 | 76.5 | 78.442 | 1420263424 | 15965216 |
| linux-x64 | 29.448 | 115.5 | 48.5 | 77.4 | 79.658 | 1460465664 | 16673056 |

These are single bootstrap observations. The driver prints entry time
rounded to tenths of a second. The last wall time and peak RSS cover the
second driver invocation including its child.

```sh
build/clock build/dartc-build --checkout="$PWD" --with="$PWD/build/dartc" build/current
shasum -a 256 build/current build/dartc
entry=$(sed -n 's/^Compiler entry //p' build/results/build.txt)
build/dartc "$entry" --symbols --report-backend --parallel=0 -o build/serial
build/dartc "$entry" --symbols --report-backend --parallel=auto -o build/auto
build/dartc "$entry" --symbols --report-backend --parallel=1,none -o build/fixed
build/clock build/serial "$entry" --symbols --report-backend --parallel=auto -o build/rebuilt
```

## Same entry and output, different running compilers

The [self activity](https://github.com/medz/dartc/actions/runs/50626097093)
rotated serial, automatic, `1,none` and a byte copy of serial. Each did
a warm-up and 11 measured builds with the same output policy, entry and
symbols. All usable compilers reported `mixed`. Strict SSA refused
`main.dart:12:14` with exit 1 because the entry point fell outside the
SSA executable subset. No strict self-build is claimed.

Every rebuild on a host produced the same automatic compiler with
symbols. The larger images below allow the separate thread observation
to select the generated worker by its entry address. The serial image
lacked that symbol. Startup measures `--help` only. The table reports
median seconds, automatic minus serial as a percentage of serial, and
the [A/A and spread threshold](methods.md#comparing-costs).

| Target | Serial | Auto | Fixed | Serial copy | Auto change | Band | Output B | Auto startup ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| macos-arm64 | 58.937 | 62.207 | 58.652 | 61.666 | +5.55% | 86.85% | 18054214 | 2.720 |
| linux-arm64 | 73.278 | 74.147 | 74.445 | 73.569 | +1.19% | 17.21% | 18752096 | 1.647 |
| linux-x64 | 78.575 | 77.146 | 77.467 | 78.349 | −1.82% | 7.70% | 19459832 | 1.585 |

All six auto and fixed comparisons remain inconclusive. The uninstrumented
times include all scheduling costs. The separate probe observed 1, 3 and
3 automatic joins and 0.440, 1.027 and 3.793 ms of worker CPU respectively.
Fixed used one helper on every host. These joins supply no positive
overlap lower bound for the compiler itself. [Per-launch data][report-builds.csv]
include warm-up index 0. [Self costs][report-self.csv] separate elapsed time,
CPU, faults, peak and median memory, retained data and image hashes.

## The previous dispatcher

[Six historical rounds](https://github.com/medz/dartc/actions/runs/49088989472)
compared [fcc45c4c](https://github.com/medz/dartc/commit/fcc45c4cd1f641095023b3b18f56bfc54e7e652c)
with [4015534d](https://github.com/medz/dartc/commit/4015534d2b6e4e4c2c4e7100a335e93e61ce69a1).
Only the old dispatcher used `--workers=2`. The table gives medians of
elapsed seconds and per-process peak RSS in MiB.

| Target | Dispatcher s | Native s | Change | Dispatcher MiB | Native MiB | Change |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| macos-arm64 | 80.045 | 77.330 | −3.39% | 2354.10 | 1746.95 | −25.79% |
| linux-arm64 | 88.815 | 91.810 | +3.37% | 2553.35 | 1676.75 | −34.33% |
| linux-x64 | 81.430 | 78.400 | −3.72% | 2571.50 | 1676.10 | −34.82% |

Linux ARM64 lost time in every historical pair, by 5.30, 0.53, 1.78,
1.19, 1.71 and 2.04 seconds. The old probe recorded 20.843 ms of CPU
across three helpers. The two revisions also produced different compiler
sizes, 18,968,672 and 18,973,456 bytes. The observations cannot isolate
the cause of the slowdown.

## Current Linux ARM64 controls

With symbols, automatic took longer than serial in seven of eleven
paired rounds on Neoverse N2. The median paired wall difference was
+1.027 s and the paired CPU difference was +1.008 s. The median wall
difference between serial and its copy in the same order was −1.444 s
(copy minus serial). The automatic median peak RSS was 1358.6 MiB
versus 1356.5 MiB for serial. Differencing the two medians and taking
the median of paired differences answer different questions.

A [second N2 job](https://github.com/medz/dartc/actions/runs/50633621381)
used ordinary compilers without `--symbols` as the `--with` arguments
to `build/dartc-build`. Each of its 48 builds wrote a new path. The
driver rebuilt the entry and automatically scheduled output on every
arm. All 48 files matched the original 15,965,216-byte `build/dartc`.
The [ordinary build results][report-ordinary.csv] exclude one preparation run
per arm. The driver prints the inner time. Wall, CPU, spread and change
include the full driver invocation. Peak is the maximum in MiB.

| Running compiler | Wall s | Spread s | Inner s | CPU s | Peak | Change | Band |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Serial | 77.236 | 2.950 | 75.4 | 77.185 | 1532.8 | — | — |
| Auto | 76.555 | 5.042 | 74.7 | 76.498 | 1532.5 | −0.88% | 13.32% |
| Fixed | 77.383 | 3.848 | 75.5 | 77.333 | 1542.3 | +0.19% | 12.20% |
| Serial copy | 77.030 | 4.610 | 75.2 | 76.979 | 1536.8 | −0.27% | 12.20% |

Auto was slower in three of eleven paired rounds. Its paired wall and
CPU differences were −0.542 and −0.545 s. The serial copy's paired wall
difference was −1.217 s. Outside the rounded entry duration, median
time per invocation was 1.848 to 1.874 s across the four arms. The
reported cgroup throttling counter did not advance during the measured
runs. Both policy differences were inconclusive. Neither the paired
costs nor the small observed worker CPU in the separate symbol run
identify an explanation for the earlier Linux slowdown.

These controls estimate today's scheduling and build costs. The old
dispatcher is absent from the fixed version. Comparing two policies of
the current compiler cannot clear the earlier 3.37% increase, and a
self-build cannot establish the speed of a generated application.

[report-self.csv]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/report/self.csv
[historical.json]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/historical.json
[tool-build.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/tool/build.dart
[report-builds.csv]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/report/builds.csv
[report-ordinary.csv]: https://github.com/medz/dartc/blob/514c58684a9ec6bcb72f584571c2aeaf3c823cd9/.github/issue-246/report/ordinary.csv
