# Testing

Follow the [contributor setup](../README.md#contributing) to apply the analyzer
patch before running the tests.

```sh
dart test                                # everything, on this machine
dart test test/language -N 'closures'    # some
```

The language specification says what programs do; the official `dart` gives the expected output. What the programs in `programs` do is told by comments next to their code, which a tool writes and checks with the official `dart`:

```sh
dart run tool/expect.dart                # checks all
dart run tool/expect.dart --update <files>
```

`support/expectations.dart` tells what comments there are. Random programs, and those that use files or C, are compared with the official `dart` when they run.

| Directory | What is tested |
| --- | --- |
| `programs` | Dart programs, with what they do |
| `language` | These programs, compiled and run, optimized and not, and optimized when collecting at every allocation |
| `driver` | The command and the compiler API, libraries used from C, `dart:ffi`, `dart:io`, isolates, TLS, random programs |
| `source` | That the official sources are the ones of the stated version |

Tests that run compiled programs do so on macOS ARM64. For Linux, give containers with glibc 2.34 or later and gcc, in which the directory for temporary files has the same path as here:

```sh
DARTC_TARGETS=linuxArm64,linuxX64 \
DARTC_LINUX_ARM64=<container> DARTC_LINUX_X64=<container> \
  dart test test/driver test/language
```
