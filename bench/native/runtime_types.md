# Runtime type tests and casts on macOS ARM64

The program sends lists with different element types, null and two named record shapes through one `Object?` parameter. A successful cast preserves the list's length and identity. Distinct fresh lists with equal contents stay distinct. A failed cast enters the program's `on TypeError` handler. A throwing list element transfers control before the test can return a constant. The native test also changes the process arguments. [Program](../../test/programs/generics/runtime_type_arguments_survive_calls.dart) · [Native test](../../test/driver/runtime_types_test.dart)

An `is` test evaluates its operand once and tests its dynamic type for subtyping. Sound null safety applies that same subtype relation to casts. A successful cast returns the operand. A list literal supplies its actual element type. The names and dynamic field types determine the record type. [Type tests and casts](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L17790-L17896) · [Sound runtime checks](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L2067-L2108) · [List literal evaluation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L10734-L10785) · [Record subtyping](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L417-L432) · [Record runtime type](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L802-L815)

The public SDK contracts used by the tests are separate. A list or iterable reports its number of elements. Each non-constant list literal creates a fresh object, and `identical` distinguishes its references from references to other fresh lists. A dynamic type error is a `TypeError`. On native platforms, `print` writes the string representation followed by a line terminator. [List.length](../../src/sdk/std/lib/core/list.dart#L420-L427) · [Iterable.length](../../src/sdk/std/lib/core/iterable.dart#L534-L540) · [identical](../../src/sdk/std/lib/core/identical.dart#L7-L25) · [TypeError](../../src/sdk/std/lib/core/errors.dart#L143-L144) · [print](../../src/sdk/std/lib/core/print.dart#L7-L19)

## Representation and retained bytes

The constructors establish the possible runtime types that travel together through a conditional and an ordinary call. The frontend asks analyzer for subtyping on their erased Dart types at compile time. The generated program selects among the answers using the actual value. Empty constant lists and null can travel as tags. A carrier that needs data borrows a frame address with one tag word followed by a length or the integer record fields in shape order. A successful cast keeps the carrier. This permits fresh-list aliases to share an address. Other list operations and covariant writes have their own migration contracts. [Frontend](../../pub/dartc_frontend/lib/src/type_tests.dart) · [Collection operations](https://github.com/medz/dartc/issues/252) · [Covariant checks](https://github.com/medz/dartc/issues/226)

The baseline is `ba9b1be2` and the implementation is `762375b1`. Both use Dart 3.14.0, the pinned analyzer patch, the same source and the normal macOS ARM64 CLI. The parent selected the legacy backend in both MIR modes. The candidate reported `backend=ssa` with `--require-ssa`. The object contract requires the `exercise` body from the new worker.

| Artifact, file / machine code in bytes | Baseline | SSA, MIR off | SSA, MIR on |
| --- | ---: | ---: | ---: |
| Signed complete program | 115,350 / 74,012 | 33,174 / 1,848 | 33,142 / 1,480 |
| C-callable object | 115,464 / 53,092 | 400 / 56 | 360 / 12 |

The optimized program imports `write`, `__error`, `poll` and `errc`. The four imports occupy a 32-byte GOT. Runtime type decisions use instruction immediates and borrowed values. The image has no separate type table. The optimized C host including its benchmark harness measures 33,720 bytes with 720 bytes of text, down from 117,320 with 53,812 bytes of text.

A record callback borrows the fields starting at slot zero. Passing it a tagged record copies the fields in record order. A setter with an `Object?` parameter receives the tagged value, while the assignment expression returns the original right-hand side. The native regression checks both field positions and uses observable calls to check single evaluation. Both MIR modes produced byte-identical complete programs and C objects before and after this correction. In seven interleaved rounds the complete program compiled in 393.3 ms at `ee960fc2` and 393.4 ms at `eae685a3`, within the 0.4% baseline repeat variation. The reviewed compiler self-build took 54.0 s and produced 16,039,926 bytes. [Callback and setter regression](../../test/driver/record_projection/effects.dart)

## Machine-code check

The C host supplies two arbitrary signed 64-bit integers. Their ordering chooses between `const <int>[]` and `const <String>[]`. The Dart predicate asks whether that value is a `List<num>`. The optimized comparison returns the same canonical 0 or 1 that the two pure continuations return. The MIR pass follows only paths of constants, known equality tests and control transfers. An unknown operation or a repeated block ends the proof. [Dart export](../../test/driver/runtime_types/exercise.dart) · [MIR transformation](../../pub/dartc_optimize/lib/src/boolean_returns.dart)

```asm
cmp  x0, x1
cset x0, lt
ret
```

Under the scalar AArch64 compare-and-set convention this needs one comparison to establish NZCV, one instruction to materialize the result and one return. Apple Clang 21 at `-Oz` produces the same 12-byte length for an independent C comparison. Its `cset w0, lt` zero-extends the bit. Dartc's entire object matches a hand-encoded control built with the same Mach-O writer. The common layout is 312 header and command bytes, 12 text bytes, four alignment bytes, a 16-byte symbol and a 16-byte string table. The linked C hosts also match byte for byte. The leaf has no stack access, calls, imports or relocations. [Control](../../pub/dartc_object/tool/runtime_type_control.dart) · [Native caller](runtime_types.c)

Z3 reads the three words from the object's text section and checks signed subtraction overflow and condition selection for all pairs of 64-bit inputs. Replacing the second input with the first or inverting the condition gives counterexamples. Another query proves the ordered-tag partition inductive step for arbitrary ranges and membership sets. Its homogeneous-range base case permits a constant result. Strict ordering of the witnesses and the subtype answers supplied by the frontend are the hypotheses. [Machine and partition proofs](../../tool/validation/runtime_types/proof.py)

## Blind model check

TLC v1.8.0 checks the native output using an independent finite subtype relation. The compiler receives Dart source containing input-dependent values. TLC receives the observed results after execution. Seed `2641135935` was drawn after the compiler was built. It permutes the values, target order, record names and payloads. The nine alternatives and twelve targets include bottom, nullable and nested element types, a covariant iterable and two different record names. Each run explores 109 states and compares 108 observations of `is`, `is!`, cast failure and the successful payload. Both MIR modes passed. In each mode, changing the tested list argument, removing target nullability from a cast, or exchanging record names failed the invariant. A separate compiler mutation compared against the accepted singleton tag plus one. Its strictly compiled program violated the same invariant on the first value and first target. A new invocation without a seed draws another challenge. [Model](../../tool/validation/runtime_types/RuntimeTypes.tla) · [Generator and native runner](../../tool/validation/runtime_types/blind.py)

## Compiler cost

One `tool/build.dart` self-build per revision took 54.9 and 55.1 seconds. The compiler grew from 16,007,094 to 16,039,926 bytes (+32,832). Peak RSS grew from 2,698 to 2,748 MiB. These single runs establish the distribution sizes and do not resolve a build-time difference.

The phase probe resolved the program and the SDK units it consumes before starting its timer. It ran through final object or signed executable bytes and matched every output to the CLI. The following are medians of seven fresh processes per artifact and mode. The parent used legacy generation for these programs. [Generation probe](../compiler/linked_step.dart) · [RSS sampler](../compiler/phase.py)

| Output | MIR | Generation | Observed peak RSS | Growth over phase entry |
| --- | --- | ---: | ---: | ---: |
| Complete program | off | 4.527 ms | 168.66 MiB | 576 KiB |
| Complete program | on | 1.825 ms | 168.41 MiB | 96 KiB |
| Object | off | 0.540 ms | 168.44 MiB | 96 KiB |
| Object | on | 0.562 ms | 176.52 MiB | 64 KiB |

## Native measurements

The host was an Apple M3 Max running macOS 27.2.1 with Apple Clang 21. Each hot trial runs 524,288 calls over 256 input pairs. The caller checks a warm-up and checks the timed checksum after stopping the monotonic clock. Eleven rounds interleave the old compiler's object, a second run of that same object and the new object. Numbers below are median throughput including the C call. The second seed was held out. [C workload](runtime_types.c)

| Seed | Comparison outcome | Baseline ns/call | SSA ns/call | SSA min–max | Median absolute baseline repeat difference |
| ---: | --- | ---: | ---: | --- | ---: |
| 91377 | false | 35.465 | 0.759 | 0.753–1.467 | 1.4% |
| 91377 | true | 36.199 | 0.756 | 0.753–0.768 | 1.9% |
| 91377 | mixed | 38.888 | 0.759 | 0.753–0.779 | 2.2% |
| 301784159 | false | 35.472 | 0.756 | 0.753–0.776 | 1.8% |
| 301784159 | true | 36.351 | 0.753 | 0.753–0.836 | 1.2% |
| 301784159 | mixed | 39.294 | 0.753 | 0.753–0.772 | 1.9% |

Median hot-process peak RSS was 1.891 MiB before and 1.750 MiB after for each cohort. A separate one-second sample of repeated calls captured 340 of 346 baseline loop samples below the export's call instruction. The optimized export had 395 samples at its 12-byte leaf, with no callee. This comparison includes all work associated with the legacy C entry and its representation.

Whole-process measurements interleaved baseline, candidate and baseline repeat. The complete CLI compile used the same `--experimental-ssa --target=macos-arm64` on both revisions. The unrelated `integer_steps` control produced byte-identical objects. The launch differences were within the repeat variation.

| Job | Rounds | Baseline median | Candidate median | Paired change | Baseline repeat | Peak RSS before / after |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| Compile complete program | 7 | 771.3 ms | 405.0 ms | −47.0% | 0.6% | 214.3 / 175.5 MiB |
| Compile integer control | 7 | 293.9 ms | 292.2 ms | −0.6% | 1.3% | 144.2 / 144.3 MiB |
| Run complete program, zero arguments | 21 | 2.047 ms | 1.988 ms | −2.8% | 2.8% | 1.781 / 1.578 MiB |
| Run complete program, five arguments | 21 | 2.038 ms | 1.965 ms | −3.6% | 4.5% | 1.797 / 1.578 MiB |

## Reproduce

At the baseline revision, run `dart tool/build.dart build/runtime-type-check/dartc-before`. After it succeeds, switch to the candidate and use the same pinned SDK. Each run builds and links both MIR modes in a fresh directory. The baseline reports which backend compiled the program. The candidate requires full SSA ownership.

```sh
set -eu
before=build/runtime-type-check/dartc-before
out=$(mktemp -d build/runtime-type-check/run.XXXXXX)
dart tool/build.dart "$out/dartc-after"
run_case() {
  compiler=$1
  dir="$out/$2"
  ownership=$3
  shift 3
  mkdir -p "$dir"
  "$compiler" test/programs/generics/runtime_type_arguments_survive_calls.dart \
    --target=macos-arm64 "$ownership" --report-backend "$@" -o "$dir/program"
  "$dir/program" alternate
  "$compiler" test/driver/runtime_types/exercise.dart --experimental-ssa \
    --target=macos-arm64 --kind=object "$@" --header "$dir/exercise.h" -o "$dir/exercise.o"
  clang -O2 -I"$dir" -c bench/native/runtime_types.c -o "$dir/host.o"
  clang -Wl,-dead_strip "$dir/host.o" "$dir/exercise.o" -o "$dir/caller"
  "$dir/caller"
  for choice in -1 1 0; do "$dir/caller" 301784159 "$choice"; done
}
run_case "$before"          before-on  --experimental-ssa
run_case "$before"          before-off --experimental-ssa --no-simplify-mir
run_case "$out/dartc-after" after-on   --require-ssa
run_case "$out/dartc-after" after-off  --require-ssa --no-simplify-mir
```

In the same shell after the four builds succeed, use their `$out` directory for the binary proof. It checks the candidate's optimized 12-byte leaf in `after-on/exercise.o`. The TLC runner compiles its own blind inputs in both modes.

```sh
set -eu
dart pub/dartc_object/tool/runtime_type_control.dart "$out/control.o"
python3 -m venv "$out/solver"
"$out/solver/bin/pip" install --no-deps --require-hashes -r tool/z3-macos-arm64.txt
"$out/solver/bin/python" tool/validation/runtime_types/proof.py "$out/after-on/exercise.o" "$out/control.o"
python3 -B tool/validation/runtime_types/blind.py "$out/dartc-after" /path/to/tla2tools.jar --seed 2641135935
```

The blind runner verifies the jar digest for TLC v1.8.0. Use `--java` to select its JVM. Changes to the frontend, optimizer or model run a fresh blind challenge with the proposed compiler. The seed in its log reproduces any failure. The native PR checks reuse their built fixtures and solver environment for the two ownership cases and the binary proof. [Blind PR check](../../.github/workflows/runtime-types.yml) · [TLC release](https://github.com/tlaplus/tlaplus/releases/tag/v1.8.0)
