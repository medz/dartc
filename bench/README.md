# Benchmarks

We compare executable size, peak memory use and elapsed time for the same Dart program compiled by dartc and the Dart SDK.

## Results

On macOS ARM64, both builds of `dart_style` produced identical output formatting the 245 Dart files in `src/lib`. Memory and time are medians of six runs. [Input files](../src/lib)

| Compiler | Executable size | Peak RSS | Elapsed time |
| --- | ---: | ---: | ---: |
| dartc | 3.84 MiB | 26.0 MiB | 367 ms |
| Dart SDK | 9.57 MiB | 54.0 MiB | 274 ms |
