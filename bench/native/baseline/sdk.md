# Same-source comparison with Dart 3.14.0

[All arms and spreads][report-sdk.csv] · [Application inputs][report-applications.csv] ·
[Call variants][report-variants.csv] · [Native controls](results.md)

Each cell gives **dartc / SDK**. Both the formatter and Markdown converter
took longer to build with dartc on all three hosts. Their dartc executables
were smaller and started faster on a one-unit input. The full documents
took longer. The Markdown throughput gap also persists as the input grows.

## Compilers

The `applications` and `sums` jobs compared `build/dartc <source> --report-backend -o <file>`
with `dart compile exe <source> -o <file>` on the same native machine
with the same lockfile, inputs, available CPUs and normal release settings.
Each invocation started a new process. There was no extra worker flag
on either main command. The samples include compilation and final emission.
Dependency acquisition and the earlier build of dartc fall outside the timer.

For clean builds each output started in a new, empty directory in each
of 11 rounds. Dependencies and filesystem caches remained available.
Warm builds reused output paths after a preparation build, over 12 rounds.
A repeated dartc command served as the A/A control. CPU is the median of
user plus system time. Peak is the largest per-run RSS in MiB.

| Host | Input | Clean s | CPU s | Peak | Warm s | CPU s | Peak |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| macos-arm64 | hello | 0.943 / 1.745 | 0.805 / 1.544 | 108.4 / 129.6 | 0.489 / 0.846 | 0.485 / 0.894 | 108.4 / 129.8 |
| macos-arm64 | sums | 0.453 / 0.749 | 0.451 / 0.789 | 108.7 / 130.0 | 0.454 / 0.729 | 0.452 / 0.775 | 108.7 / 129.9 |
| macos-arm64 | dart_style | 21.474 / 8.422 | 21.402 / 9.758 | 891.6 / 434.0 | 24.826 / 9.562 | 24.619 / 11.234 | 889.5 / 436.8 |
| macos-arm64 | markdown | 3.706 / 1.330 | 3.700 / 1.492 | 232.8 / 141.5 | 3.834 / 1.335 | 3.818 / 1.454 | 231.6 / 141.6 |
| linux-arm64 | hello | 0.682 / 0.943 | 0.681 / 1.082 | 111.0 / 121.4 | 0.684 / 0.944 | 0.683 / 1.082 | 111.0 / 121.3 |
| linux-arm64 | sums | 0.433 / 0.639 | 0.433 / 0.734 | 111.2 / 121.5 | 0.435 / 0.642 | 0.434 / 0.737 | 111.2 / 121.4 |
| linux-arm64 | dart_style | 32.090 / 10.502 | 32.080 / 12.999 | 897.5 / 419.5 | 32.550 / 10.489 | 32.541 / 12.769 | 896.5 / 419.4 |
| linux-arm64 | markdown | 5.716 / 1.596 | 5.714 / 1.836 | 236.2 / 132.7 | 5.591 / 1.569 | 5.589 / 1.813 | 236.6 / 132.8 |
| linux-x64 | hello | 0.963 / 1.246 | 0.962 / 1.423 | 113.1 / 122.0 | 0.948 / 1.233 | 0.947 / 1.405 | 113.1 / 121.9 |
| linux-x64 | sums | 0.848 / 1.172 | 0.847 / 1.320 | 113.3 / 122.2 | 0.851 / 1.173 | 0.850 / 1.321 | 113.1 / 122.1 |
| linux-x64 | dart_style | 36.564 / 12.514 | 36.560 / 15.528 | 895.4 / 420.2 | 36.725 / 12.459 | 36.719 / 15.603 | 897.2 / 422.6 |
| linux-x64 | markdown | 6.697 / 1.984 | 6.695 / 2.299 | 237.6 / 133.6 | 6.617 / 1.971 | 6.616 / 2.260 | 238.2 / 133.6 |

## Finished executables

Each of 16 rounds launched the already-built files directly. Rates
count launches of `hello` or `sums`, formatted files or whole documents
per second. `hello` prints a single line and serves as a startup control.
The text column uses the main native text section measured by the existing
benchmark. File size includes everything in the executable. Sizes refer
to the warm outputs used for these launches. The SDK's clean and warm
file sizes sometimes differed.

| Host | Program | Elapsed ms | Units/s | Peak MiB | Text B | File B |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| macos-arm64 | hello | 2.387 / 22.561 | 418.94 / 44.32 | 1.3 / 13.5 | 308 / 3008876 | 33111 / 5733600 |
| macos-arm64 | sums | 3.354 / 25.394 | 298.11 / 39.38 | 1.3 / 16.2 | 2256 / 3008876 | 33142 / 5733600 |
| macos-arm64 | dart_style | 238.056 / 212.465 | 344.46 / 385.95 | 21.7 / 56.6 | 2492936 / 3008876 | 3760536 / 10051008 |
| macos-arm64 | markdown | 79.582 / 41.964 | 12.57 / 23.83 | 10.5 / 19.2 | 508448 / 3008876 | 1182602 / 6587232 |
| linux-arm64 | hello | 0.649 / 2.688 | 1540.73 / 372.02 | 0.9 / 5.7 | 436 / 2869992 | 2912 / 6416120 |
| linux-arm64 | sums | 1.707 / 14.050 | 585.65 / 71.17 | 1.0 / 9.5 | 2396 / 2869992 | 5184 / 6416368 |
| linux-arm64 | dart_style | 255.348 / 183.698 | 321.13 / 446.38 | 25.0 / 49.8 | 2493964 / 2869992 | 3844448 / 10301664 |
| linux-arm64 | markdown | 98.849 / 33.126 | 10.12 / 30.19 | 11.7 / 12.0 | 509176 / 2869992 | 1255232 / 7186712 |
| linux-x64 | hello | 0.677 / 3.234 | 1478.05 / 309.18 | 1.1 / 6.3 | 376 / 3179282 | 2848 / 6563584 |
| linux-x64 | sums | 5.754 / 15.182 | 173.79 / 65.87 | 1.3 / 9.0 | 2456 / 3179282 | 5208 / 6563824 |
| linux-x64 | dart_style | 307.032 / 208.847 | 267.07 / 392.63 | 23.1 / 49.1 | 2633117 / 3179282 | 4009232 / 10512528 |
| linux-x64 | markdown | 133.752 / 35.720 | 7.48 / 28.00 | 12.0 / 11.9 | 541077 / 3179282 | 1297440 / 7367104 |

### Startup and sustained work

The independent `mixed` jobs used 18 rotations per input size with
the same CLI options. The formatter processed 1, 128 and 768 separate
files containing `void main() {}` followed by LF. Markdown processed
1, 256 and 4096 copies of the paragraph `See *one* and **two**.`
separated by blank lines. One-unit elapsed time includes process startup
and one operation. The rate estimates sustained throughput by dividing
the extra units in the largest input by the elapsed increase from the
middle input. This is a two-point estimate on those inputs. It is distinct
from the whole-document rates above.

| Host | Program | One unit ms | Additional units/s |
| --- | --- | ---: | ---: |
| macos-arm64 | dart_style | 6.199 / 31.753 | 20430 / 20160 |
| macos-arm64 | markdown | 3.530 / 21.404 | 12616 / 33000 |
| linux-arm64 | dart_style | 2.597 / 5.824 | 30881 / 29769 |
| linux-arm64 | markdown | 1.519 / 3.018 | 15872 / 45776 |
| linux-x64 | dart_style | 3.309 / 5.930 | 34079 / 34100 |
| linux-x64 | markdown | 1.997 / 3.166 | 12103 / 47349 |

## Contracts and limits

- [Program setup][bench-run.dart] and [answers][bench-answers.dart] pin
  the inputs and expected stdout independently. The formatter was
  `dart_style` 3.1.14 on its 82 files with `--output=show --summary=none --language-version=3.14`.
  Both executables emitted the same 11 diagnostics about a missing
  `package:dart_flutter_team_lints/analysis_options.yaml` on this input.
  The converter was `markdown` 7.3.1 with `--extension-set GitHubWeb`
  on the formatter's `CHANGELOG.md`. Both programs exited 0. Input,
  source, output and diagnostic digests accompany the measurements.
- Ordinary compilation of both applications was mixed. Strict compilation
  refused the formatter's async entry and the converter's entry outside
  the SSA subset. The [separate contract check][report-services-1.csv]
  required `_isLetterOrDigit` and `_isLetterDigitHyphenOrUnderscore` in
  `package:args/src/parser.dart` and also `ParagraphSyntax.canParse` for
  Markdown. The checked API and JIT command produced identical files.
  The native CLI produced identical text for both and an identical file
  for Markdown. For the formatter, four constant bytes differed on every
  host, along with image identifiers and, on macOS, signature bytes.
  Starting at zero-based offsets 2683847 on Mac, 194947 on Linux ARM64
  and 199319 on x64, the native bytes were `95 07 02 c6 06` against
  `f5 05 02 e6 07` for the checked build. The middle byte agreed. In
  total 84 bytes differed on Mac and 20 on each Linux host. All three
  products matched the same output contract. The cause of the constant
  difference is unresolved.
- The [list command][test-library-sums.dart] has no arguments.
  Its expected result follows from [the list calculation](results.md#the-executable-and-the-dynamic-loader).
  The strict, ordinary and warmed dartc images matched the executable
  in the native matrix.
- The full data also include six benchmark programs and 14 call variants
  per target. The six programs and `hello` produced identical ordinary
  and strict dartc executables in each host job. For the variants the
  `crossing` jobs collected fresh builds and the `latency` jobs collected
  warm builds and program launches. Each pair used the same CPU for its
  two commands. CPU models could change between jobs. Source, expected
  result, flags and dartc text and file lengths matched across these
  jobs. The strict compiler series includes the benchmark's `before`
  arm built from the same revision. Explicit dartc worker policies in
  these variants have no matching SDK policy switch. Those timings
  describe public commands under the same available CPU budget.

The SDK is used solely through public commands, program outputs and
resource and size measurements. These comparisons supply no substitute
for the per-case native controls.

[report-sdk.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/sdk.csv
[report-applications.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/applications.csv
[report-variants.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/variants.csv
[bench-run.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/run.dart
[bench-answers.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/bench/answers.dart
[report-services-1.csv]: https://github.com/medz/dartc/blob/3bce8bba03473cc9cbb926de28f36926f68cb36d/.github/issue-246/report/services-1.csv
[test-library-sums.dart]: https://github.com/medz/dartc/blob/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197/test/library/sums.dart
