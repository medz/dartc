# A compiled dartc compiling hello and itself

The Linux x64 baseline compares v0.6.1 (`7eaa33a7fc0933bc292434f4c25b9af5a84db653`) with `936ec5048f7e082a40f2eb10aa2d7ee2303c4b40`. Both compiled compilers receive the hello program, generated standalone compiler entry, package configuration and SDK sources from the latter checkout. The target is `linux-x64` throughout. [Self-host workload #230](https://github.com/medz/dartc/issues/230) · [Compiler roadmap #244](https://github.com/medz/dartc/issues/244)

From a checkout containing both revisions, put the official Dart SDK 3.14.0 on PATH. Python 3, Git, a C compiler and GNU binutils are required for the profiled run. Choose a new output directory and use an idle runner.

```sh
python3 bench/compiler/self_host/measure.py /tmp/dartc-self-host --rounds 3 --profile
```

The script clones each commit, resolves `dependencies.lock` with `dart pub get --enforce-lockfile`, applies the revision's analyzer patch with Patchwork, and checks the resulting Pub lock. Fresh and reused checkouts must resolve analyzer to the pinned Patchwork package and match its SHA-256 before either compiler builds. The tree fingerprint covers each package file’s relative path and contents, excluding Patchwork’s generated receipt. It comes from applying the tracked patch to the analyzer 14.7.0 archive identified in `dependencies.lock`. New runs record the analyzer fingerprint alongside the CPU, available CPUs, kernel, SDK revision and executable hash. Each sample is flushed to `samples.jsonl` before the next validation or workload starts. Logs and compiler binaries stay in the output directory. Benchmark runs under one parent directory hold the same advisory lock.

Each compiler **build** runs `dart run tool/build.dart <output>` from that revision, with source running on the official VM. The outer wall time and Linux peak RSS cover that whole command. Its log also reports the inner self-build time. The **workload** then invokes each resulting executable directly, with the same program, target, optimizations and output path. The hello input is `test/programs/program/hello.dart`. The self input is `.dart_tool/dartc/main.dart` from the pinned `936ec504` build, with its embedded SDK archive. Times include process start, compilation and writing the native artifact. Peak RSS is the Linux `wait4` high-water mark in KiB.

Every hello executable must print exactly `hello\n`. Every self output must itself compile that hello to an executable with the same stdout. Validation happens outside the timed interval. The runner checks each compiler's output hash across rounds. Different compiler revisions can emit different correct artifacts. Compiler order alternates by round and all workloads on the runner execute serially.

The optional profile builds a symbolized current compiler from the same standalone entry on the VM. Its ELF `.text` must match the timed compiler byte for byte. In a separate self compile a Linux process CPU timer takes a leaf instruction-pointer sample every 10 ms. It stores executable-relative PCs, marks samples outside the executable separately and saves the sampled symbol ranges. The product has to match a timed self output by SHA-256 and pass the executable hello check. Use the profile to identify where CPU samples land. It omits blocked wall time and caller stacks. [Allocation #225](https://github.com/medz/dartc/issues/225) · [Type checks #226](https://github.com/medz/dartc/issues/226) · [Strings #237](https://github.com/medz/dartc/issues/237) · [Collections #238](https://github.com/medz/dartc/issues/238) · [Focused program #253](https://github.com/medz/dartc/issues/253)

## Linux x64 observations

Intel Xeon Platinum 8573C, nine available logical CPUs, Linux 6.18.64, glibc 2.41, Dart SDK 3.14.0. One VM-driven compiler build per revision. Each workload cell gives three fresh process runs. The time column shows the median and range, with median peak RSS. The raw rows retain nanoseconds and KiB.

| Work | Compiler | Wall seconds (range) | Peak RSS, MiB | Output bytes |
| --- | --- | ---: | ---: | ---: |
| Build compiler from source on the VM | v0.6.1 | 142.40 | 2,514.3 | 16,761,152 |
| Build compiler from source on the VM | 936ec504 | 153.09 | 2,605.4 | 16,959,904 |
| Compiled compiler builds hello | v0.6.1 | 1.477 (1.32–1.72) | 213.1 | 82,432 |
| Compiled compiler builds hello | 936ec504 | 1.574 (1.53–1.69) | 213.3 | 82,800 |
| Compiled compiler builds fixed self | v0.6.1 | 110.66 (102.89–117.32) | 2,367.3 | 16,958,944 |
| Compiled compiler builds fixed self | 936ec504 | 107.08 (102.62–111.87) | 2,364.8 | 16,959,904 |

Both VM-driven builds printed `File modified during build. Build must be rerun.` twice before succeeding. The inner times reported by `tool/build.dart` were 120.5 s for v0.6.1 and 133.1 s for 936ec504; the table uses wall time for the whole command. The fixed self source was 2,067,908 bytes. Both original build checkouts were subsequently checked against that analyzer fingerprint. All twelve workload products passed their execution checks. For 936ec504 the self output also matched the VM-built compiler byte for byte. The workload time ranges overlap on this shared host; these runs do not establish a speedup. [Raw timing, RSS, hashes and validation records](linux-x64/samples.jsonl)

### CPU samples in the current compiled compiler

In the additional self compile, 9,977 leaf samples were recorded over process CPU time. The table assigns each sampled PC once. Named families include only explicit symbols and declaring classes listed in `profile_groups.py`. The per-function report retains the original symbol names. Native heap helpers include marking, sweeping and allocation. The compiler group includes closure translation, graph processing and instruction selection. The analyzer and SDK library groups show execution inside their own code.

| Selected leaf functions | Samples | Share |
| --- | ---: | ---: |
| heap allocation and collection | 3,048 | 30.6% |
| other symbols | 2,566 | 25.7% |
| SDK maps and sets | 1,595 | 16.0% |
| SDK lists and iterators | 1,258 | 12.6% |
| runtime type tests and casts | 604 | 6.1% |
| dartc translation and optimization | 485 | 4.9% |
| analyzer AST and elements | 246 | 2.5% |
| SDK string implementations | 116 | 1.2% |
| outside executable | 59 | 0.6% |

The largest individual leaves were heap marking (1,474), allocation (684), and the linked-map value lookup (476). A sample in a map lookup does not identify its caller.

Rebuild the per-function counts and family totals from the archived run using Python 3.9 or later. This does not need Linux, Dart or a new timing run. Use a new measurement's output directory instead of `linux-x64` to decode that run.

```sh
python3 bench/compiler/self_host/profile_report.py bench/compiler/self_host/linux-x64 > /tmp/dartc-profile.json
```

The [manifest](linux-x64/profile-meta.json) records the sampling interval and verification hashes. The decoder checks the uncompressed [little-endian uint64 PCs](linux-x64/pcs.bin.gz) and [symbol ranges](linux-x64/sampled-symbols.tsv.gz) before applying the [grouping rules](profile_groups.py).
