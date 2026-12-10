# Testing

Follow the [contributor setup](../README.md#contributing) to apply the analyzer
patch before running the tests. On macOS ARM64, first build the native
fixtures with `dart run test/support/compiler.dart`.

```sh
dart test --exclude-tags ssa-verification       # ordinary tests on this machine
dart run test/support/ssa_verification.dart     # verifier tests
dart test test/language -N 'closures'           # language cases by name
dart test test/src                              # source compiler suites
```

Run the verifier wrapper from the repository root. It prepares fresh fixtures
and runs their assertions before deleting the temporary directory. It does
not reuse artifacts across invocations, including after uncommitted edits.
Pass `diagnostic` to run only the broken-edge check, or `bytes` on macOS ARM64
to check the four pure and mixed builds. With no argument, it runs the
diagnostic everywhere and the byte check on macOS ARM64. The byte check does
not run the executables.

The portable SDK and expectation checks need the workspace setup above, but
no native fixtures or containers. Run them from the repository root:

```sh
dart test test/src/source/sdk_test.dart test/support/expectations_test.dart
```

The argument fixtures in `test/src/driver/arguments_test.dart` are separate:
they run programs on macOS ARM64 and compare them to the Dart SDK.

The macOS build also writes both MIR versions of `integer_steps.o`. In a Python virtual environment, install the pinned solver and check both emitted functions. `--replay` also links and runs the overflow counterexample.

```sh
python3 -m pip install --no-deps --require-hashes -r tool/z3-macos-arm64.txt
python3 tool/verify_wrapped_add.py --replay
```

The same build produces `build/test/heap/reuse` with a validation-only SDK patch. Run `python3 tool/check_allocator.py build/test/heap/reuse` to inspect the allocator's native calls, then run `build/test/heap/reuse` to check regular collections and idle release. CI runs both before `dart test`.

The isolate inbox model and the AArch64 parallel-move proof run in their own path-filtered jobs. [Reproduction and scope](../tool/validation/README.md)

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
| `src/driver` | The source compiler's native program arguments |
| `src/source` | Patched SDK resolution, embedded SDK archives and upstream source identity |

Native tests use Python 3 to supervise test programs and C compiler subprocesses.
They run in temporary working directories and have a deadline, including for
stdin and descendant output. The local and named-container supervisors clean
up the test's process group. Use disposable containers for tests whose
children deliberately change session. Rerun the reported Dart test to
regenerate its temporary inputs.

The default language and driver test target is macOS ARM64. Without an execution
host, language tests still generate code for other targets, but do not run it.
Lowering is shared within one fixture only when the operating system and
optimization/collection settings match. Each target still emits its own machine
code. An emission for another architecture is not a native execution.
Check the runner's target and mode selection without compiling a fixture:

```sh
dart test tool/test/language_build_plan_test.dart
```

On a Linux x64 machine with glibc 2.34 or later (and gcc for C fixtures), select
local execution explicitly:

```sh
DARTC_NATIVE_TARGET=linuxX64 \
  dart test test/driver/native_linux_smoke_test.dart test/language/print_test.dart
```

Use `linuxArm64` on a Linux ARM64 machine, with cases for that target.
`DARTC_NATIVE_TARGET` checks the Dart process ABI and `uname -sm` before
selecting a host, and never uses Docker. Do not set it with `DARTC_TARGETS`.
These checks verify the reported host and ABI; when reporting results, say
separately whether the host itself is emulated.

To exercise Linux in containers instead, use local Docker images with
glibc 2.34 or later and gcc. Each test command has
its own container, with the checkout mounted read-only, temporary work writable,
and loopback and Unix sockets available:

```sh
DARTC_TARGETS=linuxArm64,linuxX64 \
DARTC_LINUX_ARM64_IMAGE=<local-image> DARTC_LINUX_X64_IMAGE=<local-image> \
  dart test --exclude-tags ssa-verification test/driver test/src/driver test/language
```

Existing running containers may also be used. They need GNU `timeout` and the
temporary directory mounted at the same absolute path:

```sh
DARTC_TARGETS=linuxArm64,linuxX64 \
DARTC_LINUX_ARM64=<container> DARTC_LINUX_X64=<container> \
  dart test --exclude-tags ssa-verification test/driver test/src/driver test/language
```
