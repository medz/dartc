# Benchmarks

We compare executable size, peak memory use and elapsed time for the same programs compiled by dartc and the Dart SDK. With `build/dartc` built, run `dart run bench/run.dart` from the repository root. On Linux, measuring peak memory requires GNU `time` at `/usr/bin/time`.

For separate map/set lookup, insertion, iteration and self-host probe evidence, see [hash collection operations](collections/README.md).

## Results

On macOS ARM64, `dart_style` formatted its 82 library files and `markdown` rendered the formatter’s changelog. The small programs cover prime sieving, tree allocation and the same integer sum with and without a record. Memory and time are medians of six runs.

| Program | Compiler | Size | Peak RSS | Time |
| --- | --- | ---: | ---: | ---: |
| dart_style | dartc | 3.85 MiB | 26.95 MiB | 127.89 ms |
| dart_style | Dart SDK | 9.57 MiB | 63.03 MiB | 114.82 ms |
| markdown | dartc | 1.11 MiB | 14.25 MiB | 46.59 ms |
| markdown | Dart SDK | 6.26 MiB | 19.38 MiB | 30.81 ms |
| sieve | dartc | 96.57 KiB | 36.25 MiB | 139.31 ms |
| sieve | Dart SDK | 5.45 MiB | 80.41 MiB | 163.32 ms |
| trees | dartc | 96.57 KiB | 34.19 MiB | 48.32 ms |
| trees | Dart SDK | 5.45 MiB | 53.86 MiB | 52.03 ms |
| sum | dartc | 128.65 KiB | 1.77 MiB | 16.11 ms |
| sum | Dart SDK | 5.45 MiB | 13.69 MiB | 32.53 ms |
| record_sum | dartc | 128.65 KiB | 6.27 MiB | 28.07 ms |
| record_sum | Dart SDK | 5.45 MiB | 13.69 MiB | 30.8 ms |
