# Fama formatting inside a Rust process

This Linux x64 workload rebuilds the static library from Fama's Dart source and links it through the upstream `fama-dart` crate. The Rust example calls the shipped `FORMATTER.format` and `FORMATTER.format_batch` implementations. The release profile, native build script and Cargo dependency lock come from Fama commit `6d9b0790d9f562bb37a0e7694fa891eb7db2591f`. [Fama host](https://github.com/AkaraChen/fama/tree/6d9b0790d9f562bb37a0e7694fa891eb7db2591f/formatters/dart)

Install the official Dart SDK 3.14.0, Rust 1.100.1, a GNU C toolchain, binutils, zstd and Python 3. Run from the dartc checkout. The directory argument must be new. The default baseline uses the published dartc 0.6.0 and dart_style 3.1.14 from Fama's checked-in Pub lock.

```sh
python3 bench/fama/measure.py /tmp/fama-baseline --workers 9
```

The runner also accepts a second compiled dartc. Pass its absolute path, source commit and executable SHA-256 with `--candidate`, `--candidate-revision` and `--candidate-sha256`. It rebuilds from the same formatter source for both compilers. The native library uses `min(64, sysconf(_SC_NPROCESSORS_ONLN))` workers. The runner checks the declared value before starting. On a host with a different count, specify and report that count for both builds. Fama uses the online CPU count even under a narrower affinity mask.

To rebuild the second compiler used for the recorded comparison, run these commands from this benchmark's checkout with the pinned Dart SDK on PATH. The dependency file is identified by both its Git commit and SHA-256.

```sh
bench_root=$PWD
compiler_src=$(mktemp -d)
git clone --quiet https://github.com/medz/dartc.git "$compiler_src/dartc"
cd "$compiler_src/dartc"
git checkout --quiet --detach 936ec5048f7e082a40f2eb10aa2d7ee2303c4b40
curl -fsSLo pubspec.lock https://raw.githubusercontent.com/medz/dartc/c54bcf5e4a5d25cd9f1ed397eb1b82c7caf3e64a/bench/compiler/self_host/dependencies.lock
echo '00364331c05dff14d53e0f48940027a8cf74671aaf05c01abfbb0876cbdd4e64  pubspec.lock' | sha256sum -c
dart pub get --enforce-lockfile
dart run patchwork apply analyzer
dart run tool/build.dart
cd "$bench_root"
python3 bench/fama/measure.py /tmp/fama-ab --workers 9 \
  --candidate "$compiler_src/dartc/build/dartc" \
  --candidate-revision 936ec5048f7e082a40f2eb10aa2d7ee2303c4b40 \
  --candidate-sha256 eef43224663df3deeaf707a7ee5093dae762842f60d2be3c5551811d3d7a49f5
```

The corpus takes the first 64 Dart files under the pinned dart_style package's `lib/`, sorted by path. Odd slots have one extra leading newline. The 617,915 input bytes produce 617,883 reference bytes. Thirty-two slots change and 32 exercise Fama’s unchanged-slot path. The single-file input is the 332-byte `lib/dart_style.dart`. Each slot is formatted with the same package on the official SDK using its latest language version, width 80 and LF. The manifest records the source, input and expected hashes. Any single-file or batch byte mismatch stops the run before collection. A differing slot saves the returned file and reports the first differing byte. Each subsequent call checks every returned Rust string against its expected bytes.

A cold sample starts a fresh Rust process, loads the corpus and expectations, then times the first single-file call with `Instant`. A separate parent clock runs from process creation to the readiness line. A batch sample starts one process, warms it with two 64-file calls and records the next 20 calls. The call interval includes the Rust adapter, FFI, formatting, worker completion and construction of the returned vector. Byte checks and per-batch reads of Linux `VmRSS` follow the interval and the returned strings have been dropped when RSS is read. Five rounds alternate compiler order. SDK formatting supplies the byte reference.

The stripped size delta compares the Rust example with a build of the same source returning the input strings in place of invoking Fama. The control shares the corpus reader, verification and reporting code. This measures the linked contribution to this formatter host. The full multi-formatter Fama CLI has a different link graph.

Run `python3 bench/fama/summary.py /tmp/fama-baseline/samples.jsonl` to recompute the report. Each round’s throughput divides its timed file count by its total call time. The summary gives each complete round equal weight.

The output directory retains per-call timings and resident memory in `samples.jsonl`, the per-slot corpus manifest, inputs, expected output, generated headers, rebuilt archives, stripped hosts and the control executable. The serial timing lock is shared by runs that use the same parent directory. [Application baseline #224](https://github.com/medz/dartc/issues/224) · [Workloads #246](https://github.com/medz/dartc/issues/246) · [Release qualification #275](https://github.com/medz/dartc/issues/275)

## Linux x64 observations

The machine was an Intel Xeon Platinum 8573C with nine online and available logical CPUs, Linux 6.18.64 and glibc 2.41. The SDK reference and both native hosts agreed on the first single call and all 64 batch slots before timing started. All subsequent outputs passed the same byte checks. Each compiler produced five cold and 100 timed warm batch samples. The timing lock was held for the full comparison. [Corpus and per-slot hashes](linux-x64/corpus.json) · [Raw timing, RSS, build sizes and hashes](linux-x64/samples.jsonl)

| Measurement | dartc 0.6.0 | dartc 936ec504 |
| --- | ---: | ---: |
| Process start to ready for single call, median | 2.576 ms | 1.795 ms |
| First single call in that process, median | 0.684 ms | 0.648 ms |
| Warm files/s, median of five rounds (range) | 598.22 (585.44–622.90) | 854.58 (848.09–909.17) |
| Batch process ready, median RSS | 2.83 MiB | 2.86 MiB |
| After second warmup, median RSS | 15.88 MiB | 6.89 MiB |
| After final timed batch, median RSS | 23.10 MiB | 12.59 MiB |
| RSS range after dropping all timed outputs | 8.27–32.05 MiB | 7.04–20.64 MiB |
| Stripped formatter host | 5,442,520 B | 4,324,512 B |
| Added to the 311,752 B stripped control | 5,130,768 B | 4,012,760 B |
| Rebuilt archive, raw / zstd | 7,787,086 / 1,258,115 B | 6,140,544 / 1,065,038 B |

The RSS series covers 22 calls in each long-lived batch process. These figures describe this corpus, host and compiler pair. The archive includes source-path metadata. Rebuilding v0.6.0 under a shorter checkout directory produced identical ELF text and a 16-byte smaller read-only data section. The published hashes identify the artifacts from the timed run.
