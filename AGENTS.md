dartc compiles the Dart language ahead of time to executables, object files and libraries, with no C compiler or linker. The `third_party/language` Git submodule pins the language sources for Dart 3.14. Use `specification/dartLangSpec.tex` and the applicable feature specifications in `accepted/` inside that checkout. Initialize it with `git submodule update --init third_party/language`; `third_party/co19` pins the official conformance suite for the same version. JavaScript interop and `dart:mirrors` are out of scope. What is not done is in the GitHub issues.

## Commands

After cloning or changing dependencies, run `dart pub get` and then `dart run patchwork apply`.

```sh
dart test                                     # the product's tests; each pub/ package and fuzz/ has its own
dart test -P conformance                      # co19; CO19_SHARD=0/16 selects the first of 16 workers
dart run tool/co19_report.dart <report.json>  # totals its JSON reports
cd fuzz && dart run dartc_fuzz --seconds 600  # finds differences from the official dart; the specification decides each
dart tool/build.dart --checkout="$PWD"        # build/dartc; --with=<dartc> for another seed, --release for every target
dart run bench/compare.dart --with=<dartc> <before> [after]  # bytes/time; --conformance adds co19
```

`std/` holds the public interfaces of the standard libraries, without bodies. `pub/dartc_libraries` implements them.

## Where code goes

Build each capability independently in `pub/`. Start with a caller, the observable contract and the current SSA pipeline. Explain which data, checks and services that program actually needs.

`pub/` is the only compiler. Never bring code of the retired compiler, which the history holds, back into it. Delete replaced code in the same change. Resolve missing contracts before expanding scope. Only `tool/std.dart` changes the interfaces in `std/`.

macOS ARM64, Linux ARM64 and Linux x64 all build executables, objects, static libraries and shared libraries. A historical platform restriction, sample implementation or checked box cannot narrow [native acceptance](ARCHITECTURE.md#native-acceptance).

## Rules

- Ground a language requirement in a normative clause of the pinned specification or an adopted feature for the target version. Keep its conditions, including any freedom it gives implementations. For a public library guarantee, use its declaration and documentation comment in `std/`, not notes there on how a platform implements it. For FFI, use the C ABI (`dart_api_dl.h`). The official documentation site, SDK examples, implementation notes and output from the official `dart` describe that implementation. Where the official `dart` differs from the specification, an issue decides and the test program tells why with `// official: …`.
- Agreement with the official `dart` proves nothing, since its bugs agree too. Derive every expected result from a clause.
- Match optimized C in speed and size. Beating it is not a goal.
- Design from the language, never from an implementation of it. How the Dart SDK represents values, calls, errors and the runtime is no reference. Code in `pub/` pays only for what the language requires of the program it compiles.
- Correctness never depends on optimization or on facts about the whole program's heap. Every stage ends for a stated reason, not by a budget or timeout. Later stages never ask earlier ones to start again.
- What is not supported is refused with its position (`Not supported yet: …`). Never generate code that may be wrong.
- No code for features that are not there yet.
- Every refactor, new SSA capability or performance change includes its native parallel support on all supported targets (#392). Exercise eligible work and required serial behavior in the same change, including when adding a target.
- CI checks correctness only. Measure performance locally for the change at hand, never in CI.
- A change for speed, size or compiling shows what `tool/build.dart` tells before and after: the time dartc takes to build itself and the bytes it makes.

## Tests

Exploratory tests build through `test/support/compile.dart` and can skip unsupported programs. Only claim an implemented capability when its required tests run.

The `native` tests cover guarantees on each supported host. A refusal or skip cannot establish support. Verify the ordinary command, execute the binaries, and require the named functions for C callers. Run `dart test --tags native`. Keep performance timing out of tests.

- The language is co19's: `test/conformance_test.dart` runs it. A run-time test passes by exiting normally, a static error test by being refused at a marked line.
- `test/programs` holds what co19 cannot tell: decisions against the official `dart`, each with an `// official:` line, and regressions that fuzzing saves. Each program prints what its `.out` file holds.
- The other tests in `test/` are for what users see besides the language: the command, and libraries called from C.
- A package's contract is tested in `pub/<package>/test/` through its documented entry points.
- An object test names the functions the compiler must build.
- SSA is verified whenever asserts are on, as in every test.
