dartc compiles the Dart language ahead of time to executables, object files and libraries, with no C compiler or linker. The `third_party/language` Git submodule pins the language sources for Dart 3.14. Use `specification/dartLangSpec.tex` and the applicable feature specifications in `accepted/` inside that checkout. Initialize it with `git submodule update --init third_party/language`. JavaScript interop and `dart:mirrors` are out of scope. What is not done is in the GitHub issues.

## Commands

After cloning or changing dependencies, run `dart pub get` and then `dart run patchwork apply analyzer`.

```sh
dart test --exclude-tags ssa-verification    # ordinary tests, also analysis and formatting
dart run test/support/ssa_verification.dart   # verifier tests with fresh fixtures
dart test test/language -N 'part of a name'   # some
dart run tool/expect.dart --update <files>    # writes what test programs do, as the official dart does it
dart run tool/build.dart                      # dartc built by dartc, build/dartc; --release for every target
```

`test/support/hosts.dart` tells which targets the tests run on. The standard libraries are `src/sdk/std`, the official sources, patched by `src/sdk/native`.

## Where code goes

The compiler is being rebuilt as the packages in `pub/`, as `ARCHITECTURE.md` describes and issue #244 orders. New capability goes into `pub/`. `src/` is the existing compiler, built after the official VM and AOT compiler: it takes only the wiring that calls `pub/` through `dartc_driver` and deletions of what `pub/` replaces. `test/code_rules_test.dart` records how many files and lines `src/` has, so a change that grows it shows that in its diff.

## Rules

- Ground a language requirement in a normative clause of the pinned specification or an adopted feature for the target version. Keep its conditions, including any freedom it gives implementations. For a public library guarantee, use its declaration and documentation comment in `src/sdk/std`, not notes there on how a platform implements it. For FFI, use the C ABI (`dart_api_dl.h`). The official documentation site, SDK examples, implementation notes and output from the official `dart` describe that implementation. Where the official `dart` differs from the specification, an issue decides and the test program tells why with `// official: …`.
- Design from the language, never from `src/`. How `src/` represents values, calls, errors and the runtime follows the official implementation and is no reference. Code in `pub/` pays only for what the language requires of the program it compiles.
- Correctness never depends on optimization or on facts about the whole program's heap. Every stage ends for a stated reason, not by a budget or timeout. Later stages never ask earlier ones to start again.
- What is not supported is refused with its position (`Not supported yet: …`). Never generate code that may be wrong.
- No code for features that are not there yet.
- Use the [codegen performance skill](.agents/skills/dartc-codegen-performance/SKILL.md) by default when implementing or reviewing changes to generated programs, including frontend and standard-library migration, runtime services and linking. Establish the complete program's baseline before editing.
- A change for speed, size or compiling shows what `tool/build.dart` tells before and after: the time dartc takes to build itself and the bytes it makes.
- A pull request claiming a change in speed or size includes a `dartc-benchmark` fenced JSON block with `before` and `after` (full commit hashes), and the shared `target` and `options`. Use `[]` for default options. Point to the measurements and explain why they represent the intended workload. CI reuses the native smoke results for executable ownership and execution.

## Tests

The programs in `test/programs/<area>` are the main tests; each runs compiled, optimized and not. Write the program, run `tool/expect.dart --update` on it and look at what the official `dart` did; only `// error` comments are written by hand. Other tests are for what users see besides the language: the command, the compiler API, libraries used from C, `dart:ffi`, `dart:io` and isolates, in `test/driver` and `test/src/driver`. Keep root language and `src` coverage at those observable entry points; do not test private compiler implementation details. Put unit tests of workspace package contracts under the owning `pub/*/test/` directory. Test documented public package entry points with observable outputs, and keep compiler/API/native integration coverage for end-to-end behavior.

A program passes whichever compiler builds it, so a passing program does not show that `pub/` built it. A test of an object built with `--experimental-ssa` names the functions `pub/` must build, and records the bytes of an object that `pub/` builds alone. A change to those bytes says why.

## Style

Dart 3.14 throughout: primary constructors, dot shorthands, null-aware elements, records and patterns. Comments are short plain sentences that say what something is for. Commits follow Conventional Commits.
