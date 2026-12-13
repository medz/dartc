dartc compiles the Dart language ahead of time to executables, object files and libraries, with no C compiler or linker. The `third_party/language` Git submodule pins the language sources for Dart 3.14. Use `specification/dartLangSpec.tex` and the applicable feature specifications in `accepted/` inside that checkout. Initialize it with `git submodule update --init third_party/language`; `third_party/co19` pins the official conformance suite for the same version. JavaScript interop and `dart:mirrors` are out of scope. What is not done is in the GitHub issues.

## Commands

After cloning or changing dependencies, run `dart pub get` and then `dart run patchwork apply analyzer`.

```sh
dart test                                     # the product's tests; each pub/ package and fuzz/ has its own
dart test -P conformance                      # co19 through pub/ alone
dart test -P conformance-mixed                # co19 in the default mixed build; tool/co19_report.dart totals the JSON reports
dart test -P conformance-both                 # both builds per entry; CO19_SHARD=0/16 selects the first of 16 workers
cd fuzz && dart run dartc_fuzz --seconds 600  # compares generated programs with the official dart
dart run tool/formal.dart                     # Lean proofs, checked against the code, with the Lean tool/setup.dart pins
seed=/absolute/path/to/verified/dartc
mkdir -p build
"$seed" tool/build.dart -o build/dartc-build
build/dartc-build --checkout="$PWD" --with="$seed" # build/dartc; --release for every target
dart run bench/compare.dart --with="$seed" <before> [after]  # bytes/time; --conformance adds co19
```

The standard libraries are `src/sdk/std`, the official sources, patched by `src/sdk/native`.

## Where code goes

Build each capability independently in `pub/`. Read [the migration order](ARCHITECTURE.md#integration-with-the-existing-compiler) and [#244](https://github.com/medz/dartc/issues/244) before starting. A list of old files in an issue names what to delete. It supplies no design. Start with a caller, the observable contract and the current SSA pipeline. Explain which data, checks and services that program actually needs.

Delete the superseded code in `src/` with its last caller. Only an explicitly authorized cutover such as #364 may also redirect existing calls directly through `dartc_driver` to the new public API. Name those calls and the code retired. Add no implementation, adapter, parallel runtime or new legacy bridge. Never transplant, translate, rename or embed legacy code in `pub/`, or hide it behind an SDK overlay, analyzer exclusion or dependency exception. Resolve missing contracts before expanding scope. Keep the pinned upstream library sources intact until #274.

macOS ARM64, Linux ARM64 and Linux x64 all select SSA by default for supported executable, object and static-library code. Shared library bodies still use the existing compiler. A historical platform restriction, sample implementation or checked box cannot narrow [native acceptance](ARCHITECTURE.md#native-acceptance).

## Rules

- Ground a language requirement in a normative clause of the pinned specification or an adopted feature for the target version. Keep its conditions, including any freedom it gives implementations. For a public library guarantee, use its declaration and documentation comment in `src/sdk/std`, not notes there on how a platform implements it. For FFI, use the C ABI (`dart_api_dl.h`). The official documentation site, SDK examples, implementation notes and output from the official `dart` describe that implementation. Where the official `dart` differs from the specification, an issue decides and the test program tells why with `// official: …`.
- Design from the language, never from `src/`. How `src/` represents values, calls, errors and the runtime follows the official implementation and is no reference. Code in `pub/` pays only for what the language requires of the program it compiles.
- Correctness never depends on optimization or on facts about the whole program's heap. Every stage ends for a stated reason, not by a budget or timeout. Later stages never ask earlier ones to start again.
- What is not supported is refused with its position (`Not supported yet: …`). Never generate code that may be wrong.
- No code for features that are not there yet.
- Every refactor, new SSA capability or performance change includes its native parallel support on all supported targets (#392). Exercise eligible work and required serial behavior in the same change, including when adding a target.
- Use the [codegen performance skill](.agents/skills/dartc-codegen-performance/SKILL.md) for every change to generated programs, including frontend, standard libraries, runtime and linking. Establish a complete program baseline before editing. Measure against equivalent hand-written C and hand-written assembly on each target. Require at least C performance. A faster result than the old compiler alone leaves this open.
- A change for speed, size or compiling shows what `tool/build.dart` tells before and after: the time dartc takes to build itself and the bytes it makes.
- For changes to production Dart in `pub/`, run `dart tool/acceptance.dart <base> <pr.md>`. Include the [per-host benchmark blocks](bench/README.md#native-references) for the PR head. Report unchanged artifacts only where generated output is unaffected. Every speed or size claim still needs a before/after comparison. CI checks the migration boundary and reported evidence. Review the actual sources, workloads and results.

## Tests

Exploratory tests build with `pub/` alone through `test/support/compile.dart` and can skip unsupported programs. Only claim an implemented capability when its required tests run.

The `native` tests cover guarantees on each supported host. A refusal or skip cannot establish support. Verify the ordinary command and `--require-ssa --report-backend`, execute the binaries, and require the named SSA bodies for mixed calls and C callers. Run `dart test --tags native`. Keep performance timing out of tests.

- The language is co19's: `test/conformance_test.dart` runs it. A run-time test passes by exiting normally, a static error test by being refused at a marked line. `test/conformance_mixed_test.dart` runs it in the default mixed build, to measure how much of each program `pub/` builds.
- `test/programs` holds what co19 cannot tell: decisions against the official `dart`, each with an `// official:` line, and regressions that fuzzing saves. Each program prints what its `.out` file holds.
- The other tests in `test/` are for what users see besides the language: the command, and libraries called from C.
- A package's contract is tested in `pub/<package>/test/` through its documented entry points.
- An object test names the functions `pub/` must build.
- SSA is verified whenever asserts are on, as in every test. Algorithms are proved in `formal/lean`. A proof binds code through `dart run tool/formal.dart`, which has Lean check what the code produces with a checker it proves sound; `tool/setup.dart` pins Lean.

## Style

Dart 3.14 throughout: primary constructors, dot shorthands, null-aware elements, records and patterns. Comments are short plain sentences that say what something is for. Commits follow Conventional Commits.
