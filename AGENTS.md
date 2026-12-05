dartc compiles Dart ahead of time to executables, object files and libraries for macOS ARM64, Linux ARM64 and Linux x64, with no C compiler or linker. What is not done is in the GitHub issues.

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

Tests run compiled programs on macOS ARM64; `test/support/hosts.dart` tells how to add Linux. Each domain is `src/lib/src/<domain>` with its entry `src/lib/<domain>.dart`. The standard libraries are `src/sdk/std`, the official sources, patched by `src/sdk/native`.

## Rules

- The language specification is the authority; the official `dart` is the oracle. Where they differ, an issue decides, `specs/README.md` records it, and the test program tells why with `// official: …`.
- Correctness never depends on optimization or on facts about the whole program's heap. Every stage ends for a stated reason, not by a budget or timeout. Later stages never ask earlier ones to start again.
- What is not supported is refused with its position (`Not supported yet: …`). Never generate code that may be wrong.
- No code for features that are not there yet.
- A change for speed, size or compiling shows what `tool/measure.dart` gives before and after, then updates its baseline.

## Tests

The programs in `test/programs/<area>` are the main tests. Write the program, run `tool/expect.dart --update` on it and look at what the official `dart` did; only `// error` comments are written by hand. When the levels of `programs()` disagree, the first that differs has the bug. New IR instructions get tests that the verifier accepts and refuses.

## Style

Dart 3.14 throughout: primary constructors, dot shorthands, null-aware elements, records and patterns. Comments are short plain sentences that say what something is for. Commits follow Conventional Commits.
