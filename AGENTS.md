dartc compiles the Dart language ahead of time to executables, object files and libraries, with no C compiler or linker. The language is Dart 3.14 as its specification defines it ([dart-lang/language@6a254a68](https://github.com/dart-lang/language/tree/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b): `specification/dartLangSpec.tex`, and `accepted/` for what it does not cover yet), with the core libraries as their API documentation defines them. JavaScript interop and `dart:mirrors` are out of scope. What is not done is in the GitHub issues.

## Commands

After cloning or changing dependencies, run `dart pub get` and then `dart run patchwork apply analyzer`.

```sh
dart test                                     # everything, also analysis, formatting and sizes; about 5 minutes
dart test test/translate -N 'part of a name'  # some
dart run tool/expect.dart --update <files>    # writes what test programs do, as the official dart does it
dart run tool/build.dart                      # the standalone compiler, build/dartc; see its --help
dart run tool/measure.dart --help             # speed, size and compiling against the official AOT
dart run tool/size.dart <program> [function]  # what the bytes are; why a function is there
```

`test/support/hosts.dart` tells which targets the tests run on. Each domain is `src/lib/src/<domain>` with its entry `src/lib/<domain>.dart`. The standard libraries are `src/sdk/std`, the official sources, patched by `src/sdk/native`.

## Rules

- dartc implements the Dart language, not a copy of the official SDK. The specification, the library documentation and the C API for FFI (`dart_api_dl.h`) say what a program does; the official `dart` only gives the expected output of that behavior. What the official VM does beyond them, such as the text of its errors, stack traces and internal names, is not a goal. Where the official `dart` differs from the specification, an issue decides and the test program tells why with `// official: …`.
- The compiler in `src/` has no users outside this repository: its design may change freely, as long as the programs behave as the language says.
- Correctness never depends on optimization or on facts about the whole program's heap. Every stage ends for a stated reason, not by a budget or timeout. Later stages never ask earlier ones to start again.
- What is not supported is refused with its position (`Not supported yet: …`). Never generate code that may be wrong.
- No code for features that are not there yet.
- A change for speed, size or compiling shows what `tool/measure.dart` gives before and after, then updates its baseline.

## Tests

The programs in `test/programs/<area>` are the main tests. Write the program, run `tool/expect.dart --update` on it and look at what the official `dart` did; only `// error` comments are written by hand. When the levels of `programs()` disagree, the first that differs has the bug. New IR instructions get tests that the verifier accepts and refuses.

## Style

Dart 3.14 throughout: primary constructors, dot shorthands, null-aware elements, records and patterns. Comments are short plain sentences that say what something is for. Commits follow Conventional Commits.
