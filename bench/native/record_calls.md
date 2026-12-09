# Returning a record from a library part

On macOS ARM64, three Dart entries export the C signature
`int64_t first(int64_t x, int64_t y)`. The direct entry returns `x`. The
local entry constructs `final p = (x, y)` and returns `p.$1`. The third
returns `_pair(x, y).$1`, with `(int, int) _pair(int x, int y) => (x, y)`
in a part of the same library. The complete fixture adds a second C entry,
`consume`, that chooses a Dart callback at run time. One callback sums both
fields and the other subtracts the second from the first. [Dart entries](../../test/driver/record_projection/calls.dart) · [Library part](../../test/driver/record_projection/pair.dart) · [C caller](../../test/driver/record_projection/calls.c)

## Native artifacts

Each cell gives object bytes, Mach-O `__text` bytes and linked C executable
bytes, in that order. Builds used `--experimental-ssa --kind=object
--target=macos-arm64` and Apple Clang with `-O2` for the C caller.
The baseline was v0.6.2 at `28bedf1d3a5381429254de21760c47326788255e`.
Its sizes agreed with MIR simplification enabled and disabled for these
four programs.

| Dart entries | v0.6.2 | MIR on | MIR off |
| --- | ---: | ---: | ---: |
| Direct return | 352 / 4 / 33,512 | 352 / 4 / 33,512 | 352 / 4 / 33,512 |
| Local record | 352 / 4 / 33,512 | 352 / 4 / 33,512 | 352 / 4 / 33,512 |
| Record returned from a part | 115,840 / 53,284 / 117,112 | 352 / 4 / 33,512 | 408 / 60 / 33,512 |
| Projection and callback | 117,096 / 54,108 / 117,160 | 1,152 / 368 / 50,216 | 1,256 / 468 / 50,216 |

With optimization on, the three single-export objects matched byte for byte.
The input `x` already occupies the return register, so their entire text is
`ret`. With optimization off, the cross-function case passes the address of
16 bytes in the caller's frame in `x8`. The private helper writes both words
and returns the address in `x0`. Its caller loads the first word. Neither
mode imports a heap allocator.

The two-entry C host observed `19 42`, `-9 -5` and `17 19` for input pairs
`(19, 23)`, `(-9, 4)` and `(17, -2)`. Both modes retain `_apply`, which
calls either `_sum` or `_difference` indirectly. Only the unoptimized
object also needs `_pair`. The only imports are the C entry mutex lock and unlock,
because the termination analysis cannot establish a bound for an indirect call.
The object also contains the mutex's 64-byte initializer and relocation
records for the callback addresses. One worker and two nonempty workers emitted
identical objects and headers within each MIR mode. [Native assertions](../../test/driver/record_projection_test.dart)

The optimized `integer_steps.o` still matches the 424-byte baseline, with 28
bytes of text. Its `callStep` has `adds`, `csel`, and `ret`. Binding an inlined
callee's parameters directly to the caller's SSA values removes four moves
and a branch from `integer_forwarding.o`, taking its text from 172 to 152
bytes and its object from 520 to 496 bytes. [Integer forwarding fixture](../../test/driver/integer_forwarding.dart)

The Dart record rules require left-to-right field evaluation and return the
value supplied for the selected field. A library includes its part units.
These properties allow the library pass to substitute known callee MIR after
argument evaluation, before sending functions to workers. [Record semantics](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L657-L680) · [Parts](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20871-L20883)

## Compiler cost

On an Apple M3 Max running macOS 27.2.1 and Dart 3.14.0, each standalone
compiler built the two-entry fixture in a fresh process with
`--experimental-ssa --kind=object --target=macos-arm64 --workers=1`.
The six rounds alternated the baseline, candidate and a second baseline run.
Every output matched its revision's reference object.

| Whole CLI, MIR on | Median elapsed | Median peak RSS |
| --- | ---: | ---: |
| v0.6.2 | 619.25 ms | 211.19 MiB |
| Candidate | 295.99 ms | 144.47 MiB |
| v0.6.2 repeat | 617.03 ms | 211.41 MiB |

The baseline used the existing backend for this input. To measure the cost
of retaining and optimizing MIR within the SSA path, the next comparison
uses the candidate in both modes. It starts after resolving the Dart and SDK
units and ends when the Mach-O bytes are ready. Each run uses one worker and
checks its bytes against the normal CLI. RSS growth is relative to the start
of that interval. A larger library repeats the six functions 128 times with
distinct names in the same two files, giving 256 C exports. [Phase probe](../compiler/linked_step.dart) · [RSS sampler](../compiler/phase.py)

| Dart functions | MIR | Median elapsed | Median phase peak RSS | Median RSS growth | Object |
| ---: | --- | ---: | ---: | ---: | ---: |
| 6 | off | 0.597 ms | 167.89 MiB | 0.063 MiB | 1,256 B |
| 6 | on | 0.603 ms | 167.90 MiB | 0.078 MiB | 1,152 B |
| 768 | off | 15.86 ms | 183.34 MiB | 4.87 MiB | 89,304 B |
| 768 | on | 16.34 ms | 183.56 MiB | 5.01 MiB | 76,504 B |

Across six alternating rounds, the paired time change with MIR on was −1.4%
for the small library and +6.1% for the larger one. Repeating the same
optimized build varied by 2.8% and 8.4% respectively. Neither timing change
exceeded repeat variation. The larger library's median phase peak rose by
0.22 MiB with optimization on. This interval also includes local optimization,
changes in reachable bodies, worker dispatch and object emission.

One host `tool/build.dart` run per revision produced 15,777,270 B in 51.7 s
before and 15,826,518 B in 51.0 s after. The compiler executable grew by
49,248 B (0.31%). A single pair does not establish a build-time trend.
