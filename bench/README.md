# Benchmarks

We compare executable size, peak memory use and elapsed time for the same programs compiled by dartc and the Dart SDK. With `build/dartc` built, run `dart run bench/run.dart` from the repository root. On Linux, measuring peak memory requires GNU `time` at `/usr/bin/time`.

`dart run bench/compare.dart --with=/path/to/dartc <before> [after] [-- <dartc options>]` compares two commits instead. Use the same verified native seed for both revisions and commit any build-driver source changes first. The comparison builds one native driver from this checkout and uses it to build each compiler from its own worktree under `.dart_tool/compare`. Both revisions must use the current workspace and standalone entry layout. The Dart SDK still prepares dependencies and checks program output. It reports what the build tool tells, then builds every program here with both. It times them alternately with the earlier commit against itself as a control, and prints the `dartc-benchmark` block a pull request carries. A gain counts only when it exceeds the control's by twice the spread. `--runs=<n>` sets the rounds, 11 by default, and `--conformance` adds co19 for both commits with every test whose result changed. Remove a commit's worktree with `git worktree remove` when it is no longer needed.

A program names its arguments on a first line `// Arguments: …`. `lists` and `kept` exercise the heap: lists given back when the calls that build them end, and old objects that come to name young ones.

[Native parallelism](parallel.md) compares the generated serial and threaded
programs, checks thread overlap and measures a compiler rebuilding itself.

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
