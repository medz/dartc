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

Some unsupported features are rejected at compile time; some library operations compile but throw when called. See the [release checks and limits](#know-what-to-expect).

## Get started

### Install dartc

Download the compiler for your machine from [Releases](https://github.com/medz/dartc/releases/latest).

1. Extract the archive for your host (for example, `dartc-macos_arm64.tar.xz`); it holds one file, `dartc`.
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

For a C caller that links a static library and reads an entire batch of results
as soon as an isolate-backed export returns, see the [isolate batch example](https://github.com/medz/dartc/tree/main/example/isolate_batch).

</details>

## Fit your build

An executable is ready to run. Libraries let you bring compiled Dart functions into another application.

| Output | Use it when… | Command |
| --- | --- | --- |
| Object file | Another build system will link the code. | `dartc math.dart --kind object -o math.o` |
| Static library | You want an archive for native linking. | `dartc math.dart --kind static -o libmath.a` |
| Shared library | Another program will load the code at runtime. | `dartc math.dart --kind shared -o libmath.dylib` |

Use `.so` for shared-library filenames on Linux. Add `--header math.h` to generate C/C++ declarations for the exported functions.

On Windows, `.obj`, `.lib` and `.dll` are the usual names, and a DLL comes with the import library that callers link. A program that links an object or a static library also names the system libraries that its Dart code uses: `ws2_32`, `iphlpapi` and `dnsapi` for the network, `secur32`, `crypt32` and `ncrypt` for secure connections, `bcrypt` for these and random numbers, and `ntdll` for the version of the system.

Functions exported by name are top-level, synchronous and not generic, and have required positional parameters. They take and give what `dart:ffi` functions do: integers, `Float`, `Double`, `Bool`, pointers, structs and unions.

## Supported platforms

| Operating system | CPU architecture | Target |
| --- | --- | --- |
| macOS | Apple Silicon / ARM64 | `macos-arm64` |
| macOS | Intel / x86-64 | `macos-x64` |
| iOS 13 or later, objects and static libraries | ARM64 device | `ios-arm64` |
| iOS Simulator 14 or later, objects and static libraries | ARM64 | `ios-simulator-arm64` |
| Android 11 (API 30) or later, libraries | ARM64 (`arm64-v8a`) | `android-arm64` |
| Android 11 (API 30) or later, libraries | x86-64 (`x86_64`) | `android-x64` |
| Linux, glibc 2.34 or later | ARM64 | `linux-arm64` |
| Linux, glibc 2.34 or later | x86-64 | `linux-x64` |
| Windows 11 or later | ARM64 | `windows-arm64` |
| Windows 11, Windows Server 2022 or later | x86-64 | `windows-x64` |

The CLI targets the host unless you pass `--target`. For example, to
compile a shared library for Linux ARM64, run

```sh
dartc math.dart --kind shared \
  --target linux-arm64 -o build/libmath.so
```

For `macos-x64`, Windows, iOS and Android, dartc refuses a program that [SSA](ARCHITECTURE.md#native-acceptance) cannot build completely. There is no release of dartc itself for Intel Macs or Windows yet.

An app links the libraries for iOS and Android with its usual build, which also signs them. A library cannot yet give C a callback of its own, so dartc refuses one for iOS that looks up the name of a host, and one for either system that opens a secure connection with `dart:io`. Calls of the app through function pointers work, and may call exports back.

Cross-compilation does not require a matching host. Running or loading the result requires the selected target environment.

In the Dart API, pass `CompileOptions(target: hostTarget!)` to
`compileProgram` or `compileLibrary` for the current host. Omitting options
or the `target` argument currently selects `Target.macosArm64`, including
on Linux. [Target options](pub/dartc/lib/src/api/options.dart)

dartc uses SSA by default for each executable, object, static library or
shared library that it supports completely. The existing compiler builds
every other one, also completely, on the targets that it supports. Use `--report-backend` to
see which compiler built the output. To refuse a program that SSA cannot
build, combine it with `--only-ssa`. [Backend checks](ARCHITECTURE.md#native-acceptance)

On Linux, an SSA executable with no remaining imports starts directly
from the kernel. It can print, allocate and run native workers without a
user-space loader or shared libraries. The same services can live inside
a C-callable object, archive or shared library. Its host supplies the
environment for loading and calling it.

Programs that the existing compiler builds, such as the Linux compiler
itself, and arbitrary dynamic symbol lookups still use a hosted environment. To check a particular executable,
run `readelf -Wld program`. An independent image has no `INTERP` program
header or `NEEDED` library. [Linux startup and services](ARCHITECTURE.md#linux-programs-without-imports)

## Know what to expect

dartc follows the Dart language specification and the documented behavior of the core libraries. Tests take their expected results from those rules and from the official co19 conformance suite, not from what another implementation prints. The [benchmarks](bench/README.md) give time, memory use and executable size for specific programs.

These checks used the [published 0.6.0 compiler](https://github.com/medz/dartc/releases/tag/v0.6.0), not a build from the current checkout.

- **Isolates and Unicode.** On macOS ARM64, a C caller linked a Dart static library that used `Isolate.run` and `RegExp(r'\p{Script=Greek}', unicode: true)`. The host read the count from an output parameter as soon as its call returned: `2` for `αβ`, `0` for `AB`. Unicode-mode `\P{…}` matches a property's complement; an unknown property name raises `FormatException`. `Isolate.spawnUri` is unsupported. Even using the running program’s own URI with default options completed with `IsolateSpawnException`. [C caller and reproduction](https://github.com/medz/dartc/issues/222#issuecomment-7519936781) · [Unicode cases](https://github.com/medz/dartc/blob/v0.6.0/test/programs/library/regular_expressions_know_properties.dart)
- **Weak references and finalizers.** On macOS ARM64 and Linux x64, a Dart executable cleared unreachable `WeakReference` targets and released `Expando` values whose keys were unreachable. The `Finalizer` callback ran on a later event turn. Neither clearing a weak reference nor calling a Dart finalizer is guaranteed. The `NativeFinalizer` fixture observed C callbacks during collection and for a remaining attachment at normal isolate-group shutdown, but none for the detached token. [Release fixture](https://github.com/medz/dartc/blob/v0.6.0/test/driver/finalizers.dart) · [Weak-reference contract](https://github.com/medz/dartc/blob/v0.6.0/src/sdk/std/lib/core/weak.dart#L71-L76) · [Dart callback contract](https://github.com/medz/dartc/blob/v0.6.0/src/sdk/std/lib/core/weak.dart#L193-L215) · [Native callback contract](https://github.com/medz/dartc/blob/v0.6.0/src/sdk/std/lib/ffi/native_finalizer.dart#L239-L254)
- **Language and libraries.** Executables on macOS ARM64 and Linux x64 used `Never` variables and SIMD operations. An `external` variable declaration compiled; reading a getter with no implementation threw `NoSuchMethodError`. Deferred code shipped in the same image: access through an unloaded prefix failed even after calling `loadLibrary()`, then succeeded after awaiting its future. [External variables](https://github.com/medz/dartc/blob/v0.6.0/test/programs/syntax/external_variables.dart) · [Deferred prefix before and after `await`](https://github.com/medz/dartc/blob/v0.6.0/test/programs/program/deferred_imports/main.dart#L79-L89)
- **I/O and traces.** Executables on macOS ARM64 and Linux x64 launched a subprocess, received a signal, round-tripped gzip and zlib data, and reported file changes. Stack traces can show Dart function names and source lines; standard-library frames refer to dartc's library sources. [I/O cases](https://github.com/medz/dartc/blob/v0.6.0/test/driver/io_test.dart) · [0.6.0 limits](https://github.com/medz/dartc/blob/v0.6.0/LIMITS.md)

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
| `--only-ssa` | Refuse a program that SSA cannot build completely. Report unsupported code at its source position and write nothing. |
| `--parallel` | Experimental. Let generated SSA code run independent work on native threads. The work and the CPUs available at run time determine the thread count. Off by default. |
| `--report-backend` | Report the output's target, backend (`ssa` or `legacy`) and the reason for a fallback. |
| `--asset <id>=<supply>` | Supply a dynamic library file, `system:<name>` for a library the system loads by name, or `process` for symbols in the running process. Repeat once per ID. A duplicate ID is an error. |
| `--no-hooks` | Run no build hooks. By default dartc compiles and runs the `hook/build.dart` of every package the program depends on, as `dart run` does, with no Dart SDK, and places the code assets they supply; `--asset` wins for the same ID. |
| `--report-assets` | Report the build hooks that ran or were reused with the backend that built each, and each code asset ID the executable references and where it is found. |
| `--target <target>` | Select an output platform. Defaults to the host. |

### Packages at run time

A program does not know where it was compiled, so it finds no package by
itself. A tool that needs the files of packages gets their configuration at run
time:

```sh
DARTC_PACKAGE_CONFIG=.dart_tool/package_config.json ./tool
```

`Isolate.packageConfig` is then this file, and `Isolate.resolvePackageUri` finds
files of the packages that it names. A relative path starts at the current
directory. The roots of the packages in the file start at the file. Without the
variable both give `null` for all packages.

### Code assets

```sh
dartc bin/server.dart -o out/server --no-hooks --report-assets \
  --asset package:dox_http_native/src/bindings.dart=build/dox_http_native-macos-arm64.dylib
```

Move `out/server` together with `out/lib/`. Files are checked against the
target and copied there. The program locates them relative to the
executable. A failed load of a supplied library reports the asset ID,
location and system error.

Linux expands `$ORIGIN`, `$LIB` and `$PLATFORM` in library names, including
their braced forms. For bundled files only, dartc changes the opening
`$` of each such token to `@`. For example, `a$LIB.so` goes to
`lib/a@LIB.so`. Other names keep their spelling. If two different names
would occupy the same path, the build reports both IDs. Use
`--report-assets` to see the actual destination and the original path.

A bundled library keeps its install name or SONAME. If the loader could take
one library for another by that name, the build reports both IDs. On macOS the
program compares every placed library with what `DYLD_LIBRARY_PATH` and
`DYLD_IMAGE_SUFFIX` would select, and reports a different file before any
library code runs.

[`@Native`](src/sdk/std/lib/ffi/ffi.dart#L2726-L2763) uses its explicit
`assetId`, then the library's `@DefaultAsset`, then its URI. Without a supply
the symbol is looked up in the process. A symbol absent from a successfully
loaded library can also [resolve there](src/sdk/std/lib/ffi/ffi.dart#L2683-L2691).
[`DynamicLibrary.codeAsset(id)`](src/sdk/std/lib/ffi/dynamic_library.dart#L37-L51)
requires a supplied ID. Each open has its own lifetime. Closing one handle
leaves other handles to the same library usable.

In an SSA executable a constant ID selects just its supply. A command
argument can name any supply, so all of them are placed. A native function
resolves its symbol at the first call and reuses the address. Use
`--report-assets --report-backend` to see placement and backend. If
neither API is reachable, unused supplies leave the executable bytes
unchanged. [Legacy builds](https://github.com/medz/dartc/issues/369)
still keep all supplies for a reachable `codeAsset` call.

If you embed the compiler through `package:dartc_compiler/driver.dart`,
migrate `buildProgram` calls that use `sdk.withAssets` to
`buildExecutable`. Pass the same supplies in the SDK and `assets`. You can
still take just the executable bytes.

```dart
final assets = AssetDemands(parseAssets(['package:app/ops.dart=process']));
final build = await buildExecutable(
  path,
  sdk.withAssets(assets.placementsFor(options.target.label)),
  options,
  assets: assets,
);
final bytes = build.bytes;
```

For file supplies, call `assets.assemble(target.label)` and await
`placeBeside(outputPath, publish)` on the result. `publish` writes the
executable. It runs once every library is ready and before any replaces an
older one. A placement without matching supplies raises
`AssetFailure`.

### Native parallelism

`--parallel` and `--parallel=auto` let the runtime choose a team on
every target. It starts helpers only when the
compiler proved independence and the program has enough work. Counts
exclude the caller, which also works. These options configure the generated
program and its build hooks.

| Option | Additional native threads |
| --- | --- |
| Omitted or `--parallel=0` | Run automatically selected work on the caller alone. |
| `--parallel=auto` | Adapt to the work, available CPUs and system load. |
| `--parallel=2,auto` | Keep up to two helpers once needed and expand automatically. |
| `--parallel=2,none` | Use up to two helpers, with no adaptive expansion. |
| `--parallel=2,6` | Keep up to two helpers once needed and expand up to six. |

For a program on this host, use
`CompileOptions(target: hostTarget!, parallel: .auto)` or, for the last row,
`CompileOptions(target: hostTarget!, parallel: Parallelism(2, maximum: 6))`.
A ceiling must be at least the resident count. For a process with a budget of four CPU
threads, `--parallel=0,3` lets the caller share work with up to three
helpers. On a single CPU, `--parallel=1,none` allows one helper to
time-share it. A positive resident count can keep helpers available under
load. Only proven independent work in a large enough batch can run on
a helper.

The compiler no longer takes `--workers`. A native dartc built by
[`tool/build.dart`](tool/build.dart) schedules its own eligible work.
The policy on the command line applies to the programs it builds.
Explicit Dart isolates and the event loop retain their own semantics.
[Eligible work and scheduling](ARCHITECTURE.md#native-parallelism) ·
[Native measurements](bench/parallel.md)

Programs that use TLS load the libraries of the system: OpenSSL 3 on Linux,
Network.framework and Secure Transport on macOS, Schannel on Windows. Before a connection begins, it
gets the library with the newest version of TLS that has all it asks for. It
keeps that library and never tries again with less. All honor the roots of the
system or of the program, check the name of the server and use certificates of
clients. If no library has what a connection asks for, it fails with a
`TlsException` that names what is missing.

| | Newest version | Chooses a protocol (ALPN) | Tells the keys |
| --- | --- | --- | --- |
| Linux, both sides | TLS 1.3 | yes | yes |
| Windows, both sides | TLS 1.3 | yes | no |
| macOS, client | TLS 1.3 | yes | no |
| macOS, server | TLS 1.2 | no | no |

On Linux an administrator can turn TLS 1.3 off, and programs then have 1.2. On
macOS no public function serves TLS 1.3 on a connection that a socket accepted,
chooses a protocol for such a server or tells the keys. A side that ends its
output while the other still sends tells that on macOS only by closing its half
of the TCP connection.

On Windows a server or client sends the certificates between its own and the
root only if the system finds them. So dartc puts these into the store of the
user for intermediate authorities, where they stay. Nobody trusts them for that.

The exit code is 0 if the output was written, 1 if the program cannot be compiled, and 64 if the command is wrong.

</details>

## Documentation

- [Compiler architecture](https://github.com/medz/dartc/blob/main/ARCHITECTURE.md).
- [Compiler API](https://github.com/medz/dartc/blob/main/pub/dartc/lib/compiler.dart): compile from Dart.
- [SDK sources](https://github.com/medz/dartc/blob/main/src/sdk/README.md).

## Contributing

A small reproducer is one of the most useful contributions you can make.

When [reporting a compiler issue](https://github.com/medz/dartc/issues), include the source, compiler release or commit, target platform, command and expected result.

To consult the pinned Dart language specification and adopted feature specifications, run `git submodule update --init third_party/language`. They are under `specification/` and `accepted/` in that checkout.

With Dart SDK 3.14.0, resolve dependencies and apply the checked-in analyzer
patch after cloning or changing dependencies.

```sh
dart pub get
dart run patchwork apply
```

```sh
dart analyze --fatal-infos
dart test
```

`dart test -P conformance` runs co19, which `git submodule update --init
third_party/co19` fetches.

### Build with a published dartc

Use a standalone dartc for the build machine as the seed. Check the seed
archive's SHA-256 against the release manifest. The release workflow pins
both a published version and its archive digest. The prepared checkout must
still have the resolved packages and patched analyzer at the locations in
`.dart_tool/package_config.json`; the native build does not resolve packages.

```sh
seed=/absolute/path/to/dartc
mkdir -p build
"$seed" tool/build.dart -o build/dartc-build
build/dartc-build --checkout="$PWD" --with="$seed"
build/dartc --help
```

The seed builds the tool and the first new compiler. The tool embeds the
standard libraries from the named checkout. It builds dartc with
`--parallel`. With an older seed, the first new compiler rebuilds itself
once to enable this option. Both stages report their time and size.
The build runs without the Dart SDK. A relative seed path is resolved from
the caller's directory and a relative output path is inside the checkout.

Pass `--release` to have the new compiler build the standalone releases and
shared compiler libraries for all three targets. The build writes the shared
libraries to `pub/dartc/native/` and the executables under `build/standalone/`.
It uses `xz` to write the archives with fixed tar metadata. The accompanying
JSON records the archive SHA-256 and the build ID and SHA-256 of each binary.
Pub packaging, testing and publishing remain separate from the native build.

```sh
build/dartc-build --checkout="$PWD" --with="$seed" --release
(cd pub/dartc && dart test)
dart pub -C pub/dartc publish --dry-run
```

To check the bootstrap, use the new compiler to rebuild the same checkout
twice in succession. Compare the second and third generations:

```sh
build/dartc-build --checkout="$PWD" --with="$PWD/build/dartc" build/dartc-2
build/dartc-build --checkout="$PWD" --with="$PWD/build/dartc-2" build/dartc-3
cmp build/dartc-2 build/dartc-3
```

---

<div align="center">

[Releases](https://github.com/medz/dartc/releases/latest) · [Release notes](CHANGELOG.md) · [GitHub Issues](https://github.com/medz/dartc/issues) · [MIT license](LICENSE)

</div>
