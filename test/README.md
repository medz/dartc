# Testing

Follow the [contributor setup](../README.md#contributing) to apply the analyzer
patch before running the tests. On macOS ARM64, first build the native
fixtures with `dart run test/support/compiler.dart`.

```sh
dart test                                # everything, on this machine
dart test test/language -N 'closures'     # language cases by name
dart test test/src                       # source compiler suites
```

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

The default language and driver test target is macOS ARM64. To exercise Linux,
use local Docker images with glibc 2.34 or later and gcc. Each test command has
its own container, with the checkout mounted read-only, temporary work writable,
and loopback and Unix sockets available:

```sh
DARTC_TARGETS=linuxArm64,linuxX64 \
DARTC_LINUX_ARM64_IMAGE=<local-image> DARTC_LINUX_X64_IMAGE=<local-image> \
  dart test test/driver test/src/driver test/language
```

Existing running containers may also be used. They need GNU `timeout` and the
temporary directory mounted at the same absolute path:

```sh
DARTC_TARGETS=linuxArm64,linuxX64 \
DARTC_LINUX_ARM64=<container> DARTC_LINUX_X64=<container> \
  dart test test/driver test/src/driver test/language
```
