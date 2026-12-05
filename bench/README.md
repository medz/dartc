# Native artifact benchmarks

This suite compares the programs that dartc and the Dart SDK deliver to a user. The proposed driver, `bench/run.dart`, builds each entry in `bench/programs/` with both compilers for the same native host. Each pair uses the same source, locked dependencies, runtime arguments and input files. Compile each executable once before collecting samples.

| Measure | What to record |
| --- | --- |
| Artifact size | Bytes in the standalone executable as delivered. Use `dartc program.dart -o app` and `dart compile exe program.dart -o app`. Record each build’s symbol settings. |
| Peak resident memory | The operating system’s peak RSS for the launched executable over one fixed workload. Collect it from the host for each invocation and convert to bytes. |
| End-to-end time | Elapsed time on a monotonic clock from launching a fresh process until it exits after completing the fixed workload. Report milliseconds, or additionally throughput when the workload has a natural unit such as files processed. |

## Running a comparison

Give each workload a known result. A small program can emit a checksum. A formatter can be checked against the expected formatted bytes for its corpus. Verify successful completion and the result before accepting a sample.

Run the two executables serially on the same machine. Alternate which goes first across rounds. Report each compiler’s absolute values, the median and spread for repeated runs, and the number of samples. Keep individual measurements with the compiler revisions or binary hashes, build flags, OS, CPU, and input revision or digest.

## Timing a specific operation

For a steady-state question such as the cost of one record projection, an entry in `bench/micro/` can reuse the workload code and time it with the official `benchmark_harness`. Define the work unit explicitly. In version 2.4.0, synchronous `BenchmarkBase.exercise()` calls `run()` ten times by default. Override `exercise() => run()` to report the time for one call. Consume the result so the operation has an observable effect. [Official harness](https://pub.dev/packages/benchmark_harness/versions/2.4.0)

The harness varies the iteration count to reach its timing window. Collect application size, peak RSS and end-to-end time from the ordinary fixed-work entry. This keeps the benchmark’s timer, reporting code and adaptive workload out of those measurements.

## First workloads

- An empty `main` gives a reference for minimum executable size and fresh-process overhead.
- Direct integer addition and a sum through a two-field record share runtime inputs and a checksum. Running both variants through both compilers shows the incremental cost of the feature within each compiler. [Record comparison](https://github.com/medz/dartc/issues/239)
- A pinned `dart_style` version formats the same corpus of Dart source files and verifies the resulting bytes. This gives an application-scale comparison alongside the small programs. [Baseline](https://github.com/medz/dartc/issues/246)
