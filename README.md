<div align="center">

# dartc

### Dart in. Native code out.

A native Dart compiler written in Dart.<br>
Build standalone programs and C-compatible libraries.

[Get started](#get-started) · [Examples](#your-first-program) · [Platforms](#supported-platforms) · [Documentation](#documentation)

</div>

---

## Write Dart. Build native.

Turn supported Dart code into a program you can distribute or a library another application can call.

| Build a program | Export a function | Choose an output |
| --- | --- | --- |
| Produce a standalone executable. | Expose a C-compatible interface with a generated C/C++ header. | Create executables, object files, static libraries or shared libraries. |

The compiler, assembler and linker are implemented in Dart. Building native outputs does not require a separate C compiler or linker.

Most of the language and of the core libraries work; [what does not](#know-what-to-expect) is listed below. A program that uses something unsupported does not compile: dartc reports where it is.

## Get started

### Install dartc

Download the compiler for your machine from [Releases](https://github.com/medz/dartc/releases/latest).

1. Extract `dartc-<target>.tar.xz`; it holds one file, `dartc`.
2. Move `dartc` to a directory on your `PATH`.
3. Check the installation:

```sh
dartc --help
```

The native compiler is self-contained. Neither it nor the executables it produces require an installed Dart SDK. Project dependencies must already be available locally; dartc does not download packages for you.

### Run dartc from pub

Run the latest release once, or use the version resolved by your project:

```sh
dart run dartc@ hello.dart -o hello
dart pub add dartc
dart run dartc hello.dart -o hello
```

The package includes a compiler library built by dartc for each supported host. The Dart SDK prepares the launcher and loads the host library. The compiler includes its standard libraries and can produce output for any supported target.

To compile from an application running on the Dart SDK:

```dart
import 'package:dartc/compiler.dart';

Future<void> main() async {
  final bytes = await compileProgram('hello.dart', CompileOptions(target: hostTarget!));
  writeProgram(bytes, 'hello');
}
```

## Your first program

Choose a standalone program or a function you can use from native code.

[Executable](#example-executable) · [Native library](#example-native-library)

<a name="example-executable"></a>

<details open>
<summary><strong>Executable · Compile and run a program</strong></summary>

Save this as `hello.dart`:

```dart
void main(List<String> names) {
  print('Hello ${names.isEmpty ? 'world' : names.join(', ')}!');
}
```

Compile and run it:

```sh
dartc hello.dart -o hello
./hello Ada Grace
```

```text
Hello Ada, Grace!
```

For a Dart project, resolve its dependencies before compiling the entry point:

```sh
dart pub get
dartc bin/main.dart -o app
```

Assertions are disabled by default. Use `--enable-asserts` to check those outside the standard libraries.

Entry points can be synchronous or async, with optional command-line arguments. Normal completion uses `dart:io`'s `exitCode` after pending events finish, defaulting to zero; the Dart return value is discarded. `exit(code)` terminates immediately, while `sleep(duration)` blocks event delivery for the requested duration.

Pass compilation declarations for `String.fromEnvironment`, `int.fromEnvironment`, `bool.fromEnvironment` and `bool.hasEnvironment`:

```sh
dartc bin/main.dart -o app -DAPP_NAME=demo --define DEBUG=false
```

Declarations also select conditional imports and exports. They are separate from the program's OS environment. The compiler itself supplies `dart.library.*` and `dart.vm.product`; callers cannot override them.

</details>

<a name="example-native-library"></a>

<details>
<summary><strong>Native library · Export and call a function</strong></summary>

In a Dart package, add dartc as a dependency:

```sh
dart pub add dartc
```

Save this as `math.dart`:

```dart
import 'dart:ffi';
import 'package:dartc/interop.dart';

@Export<Int64 Function(Int64, Int64)>(symbol: 'math_add')
int add(int left, int right) => left + right;
```

`@Export` gives the function a native name and signature. Here, `math_add` takes two signed 64-bit integers and returns one.

Build a shared library and its C/C++ header.

On macOS:

```sh
dartc math.dart --kind shared \
  -o build/libmath.dylib --header build/math.h
```

On Linux:

```sh
dartc math.dart --kind shared \
  -o build/libmath.so --header build/math.h
```

You can load this library from a program with a compatible native calling interface. To try it using Dart FFI, create `call_math.dart`:

```dart
import 'dart:ffi';
import 'dart:io';

void main() {
  final path = Platform.isMacOS
      ? 'build/libmath.dylib'
      : 'build/libmath.so';

  final library = DynamicLibrary.open(File(path).absolute.path);
  final add = library
      .lookupFunction<Int64 Function(Int64, Int64), int Function(int, int)>(
        'math_add',
      );

  print(add(20, 22));
  library.close();
}
```

Run this caller with the Dart SDK:

```sh
dart run call_math.dart
```

```text
42
```

The caller uses the Dart SDK; the addition runs in the library compiled by dartc.

</details>

## Fit your build

An executable is ready to run. Libraries let you bring compiled Dart functions into another application.

| Output | Use it when… | Command |
| --- | --- | --- |
| Object file | Another build system will link the code. | `dartc math.dart --kind object -o math.o` |
| Static library | You want an archive for native linking. | `dartc math.dart --kind static -o libmath.a` |
| Shared library | Another program will load the code at runtime. | `dartc math.dart --kind shared -o libmath.dylib` |

Use `.so` for shared-library filenames on Linux. Add `--header math.h` to generate C/C++ declarations for the exported functions.

Functions exported by name are top-level, synchronous and not generic, and have required positional parameters. They take and give what `dart:ffi` functions do: integers, `Float`, `Double`, `Bool`, pointers, structs and unions.

## Use packages with build hooks

Some packages use a build hook to make native libraries, for example a package that loads a Rust or C library with `@Native`. Use `dartc build cli` for a program that uses these packages. The command runs the hooks and makes the same bundle as `dart build cli`:

```sh
dartc build cli -t bin/app.dart
```

```text
build/cli/<os>_<arch>/bundle/
  bin/app
  lib/<dynamic libraries>
```

Keep the `bin` and `lib` folders together. The program finds its libraries relative to its own location. You can move the full `bundle` folder. On Linux, as with `dart build cli`, a bundled library that links to another bundled library must find that library itself.

The hooks are Dart programs. To run them, the `dart` command of the Dart SDK must be on your `PATH`. A program without hooks does not need the Dart SDK. Run `dart pub get` before the build.

| Option | Purpose |
| --- | --- |
| `-t, --target <path>` | Set the entry point. Defaults to the only Dart file in `bin/`. |
| `-o, --output <path>` | Set the output folder. Defaults to `build/cli/<os>_<arch>/`. |
| `--target-os <os>` | Select `macos` or `linux`. Defaults to the host. |
| `--target-arch <arch>` | Select `arm64` or `x64`. Defaults to the host. |
| `--root-package <name>` | Set the package whose hooks run, with its dependencies. |
| `--enable-asserts` | Check assertions. |

On macOS, dartc changes the install name of each bundled library to `@loader_path/<file>` and signs the library again. Thus the bundled libraries find each other in the `lib` folder. This step needs the Xcode command line tools.

Code assets with static linking are not supported yet. dartc finds the package config from the entry point. It does not have the `--packages` option of `dart build cli`.

## Supported platforms

| Operating system | CPU architecture | Target |
| --- | --- | --- |
| macOS | Apple Silicon / ARM64 | `macos-arm64` |
| Linux, glibc 2.34 or later | ARM64 | `linux-arm64` |
| Linux, glibc 2.34 or later | x86-64 | `linux-x64` |

The default target matches the host. Select another platform with `--target`:

```sh
dartc math.dart --kind shared \
  --target linux-arm64 -o build/libmath.so
```

Cross-compilation does not require a matching host. Running or loading the result requires the selected target environment.

## Know what to expect

dartc follows the Dart language specification and the documented behavior of the core libraries; programs are checked against the official Dart SDK where those define what happens. Programs typically take 1 to 3.5 times as long as those that the official AOT compiler makes.

Not supported yet:

- `dart:isolate`, and of `dart:io` subprocesses, signals, compression and watching files.
- Deferred imports, variables of type `Never`, `external` variables, operations on SIMD values.
- Stack traces have no text.
- `Expando`, `WeakReference` and `Finalizer` keep objects alive. Native finalizers run when the program ends.
- `\p{…}` in regular expressions throws when used.

JavaScript interop and `dart:mirrors` are out of scope.

<details>
<summary><strong>Command reference</strong></summary>

```sh
dartc <source.dart> -o <output> [options]
```

| Option | Purpose |
| --- | --- |
| `-o <path>` | Set the required output path. |
| `--kind <kind>` | Select `exe`, `object`, `static` or `shared`. Defaults to `exe`. |
| `--header <path>` | Write C/C++ declarations for native exports. |
| `-D<name>=<value>` | Declare a value for `fromEnvironment`. Also `--define`. |
| `--enable-asserts` | Check assertions. |
| `--symbols` | Keep the names of functions, which profilers and debuggers show. |
| `--experimental-ssa` | Compile supported integer functions through SSA MIR when producing macOS ARM64 object files. |
| `--target <target>` | Select an output platform. Defaults to the host. |
| `--native-assets <path>` | Read the locations of `@Native` assets from a `native_assets.yaml` file, in the format that `dart build` writes. `dartc build cli` writes this file for you. |

Programs that use TLS load system OpenSSL 3 on Linux and system LibreSSL on macOS. Both support ALPN, honor system trust, application-provided roots and client authorities, and verify the peer hostname. On macOS, LibreSSL 48 supports TLS 1.3 and LibreSSL 46 supports TLS 1.2. System LibreSSL can log TLS 1.2 keys and reports a TLS exception if the connection requests TLS 1.3 key logging.

The exit code is 0 if the output was written, 1 if the program cannot be compiled, and 64 if the command is wrong.

</details>

## Documentation

- [Compiler architecture](https://github.com/medz/dartc/blob/main/ARCHITECTURE.md).
- [Compiler API](https://github.com/medz/dartc/blob/main/lib/compiler.dart): compile from Dart.
- [Testing guide](https://github.com/medz/dartc/blob/main/test/README.md).
- [SDK sources](https://github.com/medz/dartc/blob/main/src/sdk/README.md).

## Contributing

A small reproducer is one of the most useful contributions you can make.

When [reporting a compiler issue](https://github.com/medz/dartc/issues), include the source, compiler release or commit, target platform, command and expected result.

To consult the pinned Dart language specification and adopted feature specifications, run `git submodule update --init third_party/language`. They are under `specification/` and `accepted/` in that checkout.

With Dart SDK 3.14.0, resolve dependencies and apply the checked-in analyzer
patch after cloning or changing dependencies.

```sh
dart pub get
dart run patchwork apply analyzer
```

```sh
dart analyze --fatal-infos
dart test
```

Build dartc with dartc, as one program that needs no other files. Without `--with=<dartc>`, the compiler that builds it runs from its source on the Dart VM:

```sh
dart run tool/build.dart
./build/dartc --help
```

`--release` then builds the compiler and its shared library for every target, writing the shared libraries to `native/` and the executables, archived with `tar` and xz, under `build/standalone/`. The repository root is the pub package; `.pubignore` selects what it publishes.

```sh
dart run tool/build.dart --release
DARTC_DISTRIBUTION=1 dart test test/distribution_test.dart
dart pub publish --dry-run
```

---

<div align="center">

[Releases](https://github.com/medz/dartc/releases/latest) · [Release notes](CHANGELOG.md) · [GitHub Issues](https://github.com/medz/dartc/issues) · [MIT license](LICENSE)

</div>
