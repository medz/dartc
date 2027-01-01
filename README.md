<div align="center">

# dartc

### Dart in. Native code out.

A native Dart compiler written in Dart.<br>
Build standalone programs and C-compatible libraries.

[![Release](https://img.shields.io/github/v/release/medz/dartc?label=release)](https://github.com/medz/dartc/releases/latest)
[![pub package](https://img.shields.io/pub/v/dartc)](https://pub.dev/packages/dartc)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[Install](#get-started) · [First program](#your-first-program) · [Platforms](#supported-platforms) · [Documentation](#documentation)

</div>

---

## ✨ Why dartc

- 📦 **Small programs.** A program holds what it uses. It needs no Dart SDK or runtime to run.
- 🔗 **Libraries for C.** Export Dart functions as object files, static or shared libraries, with a generated C/C++ header.
- 🧰 **One tool.** The compiler, assembler and linker are written in Dart. No C compiler or linker is needed.
- 🌍 **Cross-compiles.** `--target` builds for macOS, Linux, Windows, iOS and Android.

Some unsupported features are rejected at compile time; some library operations compile but throw when called. See the [release checks and limits](#know-what-to-expect).

<a name="get-started"></a>

## 📥 Install

**macOS and Linux**

```sh
curl -fsSL https://raw.githubusercontent.com/medz/dartc/main/install.sh | sh
```

**Windows** (PowerShell)

```powershell
irm https://raw.githubusercontent.com/medz/dartc/main/install.ps1 | iex
```

<details>
<summary><strong>What the scripts do, installing by hand and nightly builds</strong></summary>

The scripts check the archive of the latest release against its checksum, put `dartc` in `~/.dartc/bin` and add that directory to your `PATH`. `DARTC_INSTALL` names another directory than `~/.dartc`, and `DARTC_NO_MODIFY_PATH=1` leaves the `PATH` as it is.

To install by hand, download the archive for your machine from [Releases](https://github.com/medz/dartc/releases/latest), extract it and move `dartc` or `dartc.exe`, the one file in it, to a directory on your `PATH`.

To try what `main` has since the last release, take a [nightly build](https://github.com/medz/dartc/releases?q=nightly&expanded=true). Each day that `main` has changed and passed its checks, its archives are published as a prerelease named after the day and the commit, such as `nightly-20261225-1a2b3c4`; the last seven are kept. A nightly build reports the version of the next release and is not on pub.dev.

The native compiler is self-contained. Neither it nor the executables it produces require an installed Dart SDK. Project dependencies must already be available locally; dartc does not download packages for you.

</details>

### In GitHub Actions

This repository is also an action, which installs dartc on Linux, macOS and Windows runners and adds it to the `PATH`:

```yaml
steps:
  - uses: actions/checkout@v6
  - uses: medz/dartc@v0.10.0
  - run: dartc build hello.dart -o hello
```

It installs the release that its tag names. At a branch or a commit it installs the latest release, unless `version` names one:

```yaml
  - uses: medz/dartc@main
    with:
      version: v0.9.4
```

Releases before 0.10.0 are not actions themselves; install them with `version`, as above.

### With the Dart SDK

Run the latest release once, without installing it:

```sh
dart run dartc@ build hello.dart -o hello
```

Or install it as a command:

```sh
dart install dartc
```

Or add it to a project and use the version that the project resolves:

```sh
dart pub add dartc
dart run dartc build hello.dart -o hello
```

The package is small and holds no compiler. It starts the `dartc` of its own version: the one that the install scripts put on your machine, or else one that it downloads once from the release on GitHub, checks and keeps in the cache directory of dartc. `DARTC` names another one to start, and `DARTC_MIRROR` a server that has the files of the releases.

To compile from an application running on the Dart SDK:

```dart
import 'package:dartc/compiler.dart';

Future<void> main() async {
  await compileProgram('hello.dart', 'hello');
}
```

<a name="your-first-program"></a>

## 🚀 Your first program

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
dartc build hello.dart -o hello
./hello Ada Grace
```

```text
Hello Ada, Grace!
```

While you work on a program, dartc compiles and runs it in one step, and
`dartc check` only reports its errors:

```sh
dartc hello.dart Ada Grace
dartc check hello.dart
```

In a project, `dartc run`, `dartc build` and `dartc check` need no file. They run
the program in `bin/`, write it to `build/` and check everything in the project.
A package that has a program needs only its name:

```sh
dartc build_runner build
dartc coverage:format_coverage --help
```

`coverage` has several programs, so the name of one follows. A package that the
project does not have runs too, in its latest version or in that of
`dartc sass@1.97.0`, and the project stays as it is. dartc keeps what it compiled
in `.dart_tool`, so the next run starts at once until something changes.

Ctrl-C reaches the program that runs. dartc waits until it has ended. What it built
outside a project is deleted then.

An error that nothing catches ends the program with its text and, with `dartc run`
and `dartc test`, its stack trace. A program from `dartc build` prints the trace too
if it records traces anyway, as one with `async` functions or `catch (error, trace)`
does. A failed cast or null check may still print only its text there, unless it is
built with `-S`. Any other program prints only the text, which keeps it small.

With `dartc run` and `dartc test`, a stack trace names the file and line of each
call. After an `await` it goes on with the bodies that wait. That of a program from
`dartc build` only names functions, and not those that became part of others.

#### Lines of a built program

With `-S`, `dartc build` writes the lines to a file that stays with you. The program
always records traces then, and they tell where in its code each call is:

```sh
dartc build bin/main.dart -o app -S app.debug
./app 2> trace.txt                        # #0 parse (0x1a2b)
dartc symbolize app.debug < trace.txt     # #0 parse (lib/src/parser.dart:42)
```

`dartc symbolize` puts the lines into a trace, with the functions that became part of
others, and leaves any other text as it is. Where equal code of several places became
one, it tells up to three of them. Each build has a file of its own, so keep it with
the program. If the file has no function with that name at the place of a call, it is
from another build: `dartc symbolize` says so and ends with exit code 1. It cannot
tell if the functions are the same and only lines differ.

The file is DWARF 5 in ELF for every target, so other tools read it too, as in
`addr2line -ipfe app.debug 0x1a2b`. They tell one place for each call, and line `?`
if it could be another of the same function. Paths count from the project. Only calls
have lines, so it serves traces, and not to step through the program or to see which
lines take time. Apart from the addresses in traces and the trace of a failed check,
a program that records traces anyway has the same code as without `-S`. So a function
whose last call was compiled to a jump is missing, and so are the bodies that wait
after an `await`.

`dartc test` compiles the tests of a package, which use `package:test`, and runs
each file in a process of its own:

```sh
dartc test
dartc test test/parser_test.dart
```

In the root of a workspace, `dartc test` runs the tests of all its packages. They
become one program, which takes much less time than one for each. The tests of a
file run in the directory of its package.

It heeds `@TestOn`, `@Skip` and `@Timeout` at the top of a file, the last one
only if its `main` is not asynchronous. It does not read `dart_test.yaml` and has
no filters by name or tag.

`dartc init hello` starts a project with a program, a library and a test. In a
directory that has code already, `dartc init` only adds what makes it a project.
`dartc create` starts one from a template:

```sh
dartc create user/repo shop           # a repository on GitHub
dartc create user/repo/examples/web   # a directory in it
dartc create user/repo#v1.2.0 shop    # a branch, tag or commit
dartc create ../template shop         # a directory here
dartc create jaspr shop               # a package with a bin/create.dart
```

Every project is a template. dartc copies its files and puts the new name in place
of the old one, in `pubspec.yaml`, in imports and in the names of files. It runs
nothing from there. A package runs its own program, so dartc asks before the first
time, or does not with `--yes`.

dartc brings the packages of a project too, and needs no Dart SDK for that:

```sh
dartc add http                 # the latest version that fits
dartc add -d lints@^6.0.0      # only for the work on the project
dartc add ../near              # a directory
dartc add https://github.com/google/tuple.dart.git
dartc remove http
dartc update                   # within what pubspec.yaml allows
dartc update --latest          # beyond that
```

`build`, `run`, `test` and `check` install what is missing or not up to date, so
`dartc install` is for doing it ahead. With `--locked` it fails if `pubspec.lock`
does not fit `pubspec.yaml`. Where the variable `CI` is set, no command but `add`,
`remove`, `update` and `install` changes a lock file that is there.

What is in `pubspec.yaml` keeps its comments and layout. Other servers and
overrides are written there by hand. The lock file, the configuration in
`.dart_tool` and the cache are the ones that `dart pub` uses, so both work on one
project. Projects that `flutter pub get` prepared are left to it.
Packages of the Flutter SDK and servers that ask for a token are not supported yet.

Assertions are disabled by default. Use `--enable-asserts` to check those outside the standard libraries.

Entry points can be synchronous or async, with optional command-line arguments. Normal completion uses `dart:io`'s `exitCode` after pending events finish, defaulting to zero; the Dart return value is discarded. `exit(code)` terminates immediately, while `sleep(duration)` blocks event delivery for the requested duration.

Pass compilation declarations for `String.fromEnvironment`, `int.fromEnvironment`, `bool.fromEnvironment` and `bool.hasEnvironment`:

```sh
dartc build bin/main.dart -o app -DAPP_NAME=demo --define DEBUG=false
```

Declarations also select conditional imports and exports. They are separate from the program's OS environment. The compiler itself supplies `dart.library.*`, `dartc.library.*` and `dart.vm.product`; callers cannot override them.

</details>

<a name="example-native-library"></a>

<details>
<summary><strong>Native library · Export and call a function</strong></summary>

In a Dart package, add dartc as a dependency:

```sh
dartc add dartc
```

Save this as `math.dart`:

```dart
import 'dart:ffi';
import 'package:dartc/ffi.dart';

@Export<Int64 Function(Int64, Int64)>(symbol: 'math_add')
int add(int left, int right) => left + right;
```

`@Export` gives the function a native name and signature. Here, `math_add` takes two signed 64-bit integers and returns one.

`package:dartc/ffi.dart` is `dartc:ffi`, which dartc brings itself. Code that only dartc compiles can import that and needs no package.

Build a shared library and its C/C++ header.

On macOS:

```sh
dartc build math.dart --emit shared \
  -o build/libmath.dylib --header build/math.h
```

On Linux:

```sh
dartc build math.dart --emit shared \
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

<a name="isolates-of-libraries"></a>

The threads of a host share the top-level variables of a library and take turns:
while one is in a call, others wait. Build it with `--isolate-per-thread` to give
each thread that calls it an [isolate](https://dart.dev/language/isolates) of its
own instead. Then they run at the same time, but a variable that one of them sets
stays as it was for the others. Choose this only for a library that needs nothing
from an earlier call on another thread. The isolate of a thread ends with it. On
Android and iOS, each of them has room for 1 GB of objects. On Windows, each fiber
counts as a thread.

A library can start isolates with `Isolate.run` and `Isolate.spawn`. Each worker
has its own heap, top-level variables and event loop. The outermost call runs the
event loop of its isolate before it returns to C, so it waits for what an open
port or a timer still brings. It does not wait for a worker that goes on. That
can call C, which can call the library again and is then in the isolate of the
worker. A port with `keepIsolateAlive` set to false keeps no call from returning,
and hears of its messages when the thread calls the library again. An error that
a worker does not catch ends only that worker.

A shared library stays loaded until its last worker has ended, even if its host
unloads it before that. Have threads that called it end before you unload it, and
stop the workers of an object or a static library before you unload what it is
linked into. A thread that ends inside a callback, as with `pthread_exit`, leaves
its isolate behind, and the library then keeps all its memory when it is unloaded.
When the process ends, nothing waits for workers.

The [isolate batch example](https://github.com/medz/dartc/tree/main/example/isolate_batch)
shows how C can read its result buffers as soon as the call returns.

`Isolate.exit` and `Isolate.current.kill` end the Dart code of a library, but not
the process, which belongs to its host. The call that ends it returns, and from
then on every exported function returns zero without running, and a callback of
`dart:ffi` its `exceptionalReturn`. A kill takes effect once the call that asked for
it is done. `exit` of `dart:io` and an uncaught error still end the process.

</details>

<details>
<summary><strong>Memory outside of the heap · An experiment</strong></summary>

`package:dartc/memory.dart` reads and writes memory that no collector looks
after. A later version may change it. Isolates can work on the same memory:

```dart
import 'dart:isolate';
import 'package:dartc/memory.dart';

Future<void> main() async {
  final count = Address.allocate(8)..int64 = 0;
  final at = count.value;
  await [
    for (var i = 0; i < 4; i++)
      Isolate.run(() => Address(at).fetchAddInt64(1)),
  ].wait;
  print(count.int64); // 4
  count.free();
}
```

An `Arena` is for many small pieces that are done with together. It gives each
with `allocate`, and takes all of them back with `close`.

`@heapless` before a function says that it gets by with such memory and with
numbers. dartc then refuses to compile it where it, or anything that it calls,
makes or uses an object.

`package:dartc/thread.dart` has threads that work on such memory. `Thread.start`
runs a function with a number in one, and `join` waits for it. A thread belongs to
no isolate, so its function keeps to what `@heapless` allows, and an error in it
ends the process:

```dart
import 'package:dartc/memory.dart';
import 'package:dartc/thread.dart';

void square(int at) {
  Address(at).int64 *= Address(at).int64;
}

void main() {
  final number = Address.allocate(8)..int64 = 12;
  Thread.start(square, number.value).join();
  print(number.int64); // 144
  number.free();
}
```

The library also lets threads and isolates sleep until another one has changed such
memory: `waitInt64` and `wake` for a word, and a `Mutex` in one. A sleeping isolate
takes no messages. In a library, that needs `--isolate-per-thread` if a later call
is to wake it.

Nothing is checked, as for a pointer of C: a wrong address can end the process or
change other values. Like `package:dartc/ffi.dart`, it is a library that dartc
brings itself, `dartc:memory`. With the official `dart`, it works through
`dart:ffi`, except for the four operations that threads can use on one word at
the same time. `bool.fromEnvironment('dartc.library.memory')` tells whether those
are there.

</details>

## 🧩 Fit your build

An executable is ready to run. Libraries let you bring compiled Dart functions into another application.

| Output | Use it when… | Command |
| --- | --- | --- |
| Object file | Another build system will link the code. | `dartc build math.dart --emit object -o math.o` |
| Static library | You want an archive for native linking. | `dartc build math.dart --emit static -o libmath.a` |
| Shared library | Another program will load the code at runtime. | `dartc build math.dart --emit shared -o libmath.dylib` |

Use `.so` for shared-library filenames on Linux. Add `--header math.h` to generate C/C++ declarations for the exported functions.

On Windows, `.obj`, `.lib` and `.dll` are the usual names, and a DLL comes with the import library that callers link. A program that links an object or a static library also names the system libraries that its Dart code uses: `ws2_32`, `iphlpapi` and `dnsapi` for the network, `bcrypt` for random numbers, and `ntdll` for the version of the system.

Functions exported by name are top-level, synchronous and not generic, and have required positional parameters. They take and give what `dart:ffi` functions do: integers, `Float`, `Double`, `Bool`, pointers, structs and unions.

### The compiler as a library

A program can compile Dart without starting `dartc`. Each
[release](https://github.com/medz/dartc/releases/latest) has
`libdartc-<system>_<processor>.tar.xz` with dartc as an object, a static and a
shared library, the header `dartc.h` and an example in C. It has one function,
which takes the arguments of `dartc build` or `dartc check`:

```c
const char *arguments[] = {"build", "main.dart", "-o", "main"};
int32_t exit_code;
dartc_run(4, arguments, print, NULL, &exit_code);
```

Several threads can call it at once. The library needs no Dart SDK and no other
file, and on Linux a system with glibc. For other commands, or to be able to
stop a compilation, start the program `dartc`.
[What the library needs of your process](tool/library/dartc.h)

### The cache

A build records which packages of others it found no errors in, and later builds do not check them again. The files are in `$XDG_CACHE_HOME/dartc` or `~/.cache/dartc` on Linux, `~/Library/Caches/dartc` on macOS and `%LOCALAPPDATA%\dartc` on Windows. Set `DARTC_CACHE` to use another directory, or to nothing to keep none. You can delete the directory at any time.

<a name="supported-platforms"></a>

## 🌍 Supported platforms

| Operating system | CPU architecture | Target |
| --- | --- | --- |
| macOS | Apple Silicon / ARM64 | `macos-arm64` |
| macOS | Intel / x86-64 | `macos-x64` |
| iOS 13 or later, objects and static libraries | ARM64 device | `ios-arm64` |
| iOS Simulator 14 or later, objects and static libraries | ARM64 | `ios-simulator-arm64` |
| Android 11 (API 30) or later, libraries | ARM64 (`arm64-v8a`) | `android-arm64` |
| Android 11 (API 30) or later, libraries | x86-64 (`x86_64`) | `android-x64` |
| Linux | ARM64 | `linux-arm64` |
| Linux | x86-64 | `linux-x64` |
| Windows 11 or later | ARM64 | `windows-arm64` |
| Windows 11, Windows Server 2022 or later | x86-64 | `windows-x64` |

A program for Linux calls the kernel itself and needs no file of the system, so
it also runs where there is no C library, such as in an empty container. Only
[what asks for the C library](#the-c-library-of-linux) needs glibc, 2.34 or later.

The code for `ios-arm64` and `android-arm64` is linked into apps in our checks
but has not been verified on physical devices. The iOS Simulator and an x86-64
Android emulator run the same apps.
[Status](https://github.com/medz/dartc/issues/403)

The CLI targets the host unless you pass `--target`. For example, to
compile a shared library for Linux ARM64, run

```sh
dartc build math.dart --emit shared \
  --target linux-arm64 -o build/libmath.so
```

Cross-compilation does not require a matching host. Running or loading the result requires the selected target environment.

`compileProgram` and `compileLibrary` in the Dart API target the host too unless
`CompileOptions` names another, such as `CompileOptions(target: .linuxX64)`.
[Target options](pub/dartc/lib/src/api/options.dart)

dartc refuses a program that it does not support completely, with the position
of what is missing. [The rules of all stages](ARCHITECTURE.md#the-pipeline)

On Linux, an executable with no remaining imports starts directly
from the kernel. It can print, allocate and run native workers without a
user-space loader or shared libraries. The same services can live inside
a C-callable object, archive or shared library. Its host supplies the
environment for loading and calling it.

The Linux compiler itself is such an executable. Arbitrary dynamic symbol
lookups still use a hosted environment. To check a particular executable,
run `readelf -Wld program`. An independent image has no `INTERP` program
header or `NEEDED` library. [Linux startup and services](ARCHITECTURE.md#linux-programs-without-imports)

### Libraries in mobile apps

The usual build of an app takes the library and signs it. For Xcode, put one
static library for devices and one for the simulator in a framework:

```sh
dartc build math.dart --emit static --target ios-arm64 \
  --header build/include/math_dart.h -o build/device/libmath.a
dartc build math.dart --emit static --target ios-simulator-arm64 \
  -o build/simulator/libmath.a
xcodebuild -create-xcframework \
  -library build/device/libmath.a -headers build/include \
  -library build/simulator/libmath.a -headers build/include \
  -output build/Math.xcframework
```

Add `Math.xcframework` to the target of the app and include `math_dart.h` in its
bridging header. Swift then calls the exported functions by their names.

For Android, put a shared library for each processor where Gradle looks for
them, and let CMake link the C that Java calls:

```sh
dartc build math.dart --emit shared --target android-arm64 \
  --header app/src/main/cpp/math_dart.h \
  -o app/src/main/jniLibs/arm64-v8a/libmath.so
dartc build math.dart --emit shared --target android-x64 \
  -o app/src/main/jniLibs/x86_64/libmath.so
```

```cmake
add_library(math SHARED IMPORTED)
set_target_properties(math PROPERTIES IMPORTED_LOCATION
  ${CMAKE_SOURCE_DIR}/../jniLibs/${ANDROID_ABI}/libmath.so)
add_library(bridge SHARED bridge.c)
target_link_libraries(bridge math)
```

`minSdk` has to be 30 or more. The libraries work with memory pages of 4 and of
16 KiB. [A small app](test/mobile/android) has the C and the Java for calls in
both directions, and [its test](test/mobile_test.dart) builds and signs it with
the tools of the Android SDK alone.

<a name="know-what-to-expect"></a>

## ⚠️ Know what to expect

dartc follows the Dart language specification and the documented behavior of the core libraries. Tests take their expected results from those rules and from the official co19 conformance suite, not from what another implementation prints. The [benchmarks](bench/README.md) give time, memory use and executable size for specific programs.

JavaScript interop and `dart:mirrors` are out of scope.

A program reserves 13 GB of addresses for its heap when it first allocates, and uses memory only for what the heap holds. On Linux, `ulimit -v` and `vm.overcommit_memory=2` can refuse that. The program then says `No memory for the heap.` and ends with exit code 1.

<details>
<summary><strong>Command reference</strong></summary>

```sh
dartc [options] <source.dart or package> [arguments]
dartc build [source.dart] [-o <output>] [options]
dartc run [options] [source.dart or package] [arguments]
dartc test [options] [files or directories]
dartc check [source.dart] [options]
dartc symbolize <file>
dartc init [directory]
dartc create [options] <template> [directory]
dartc install [--locked]
dartc add [-d] <package> ...
dartc remove <package> ...
dartc update [--latest] [packages]
```

`build` compiles a program or a library: `dartc build app.dart -o app`. Without
`-o`, a program goes to `build/` in its project. `run` compiles a program, runs it
with the arguments behind its name and ends with its exit code. It takes the
options for programs, and is what dartc does without a command. A name that is
also a command needs it: `dartc run test` runs the package `test`. Where no source
file is named, `build` and `run` take `bin/<project>.dart`, or the only program
in `bin/`. `test` compiles the tests below
`test/`, or those that are named, to one program in `.dart_tool/dartc`, runs it
for each file and checks assertions. `check` reports the errors of a program or
a library and its packages, or of all files of a project, and takes `--define` and
`--diagnostics`. `init` starts a project, and `create` starts one from a template.
`install` gets the packages that a project depends on, `add` and `remove` change which,
and `update` goes to newer versions of all or of those that are named. A package
to add is a name, with versions behind an `@` or without, a directory, or the
address of a Git repository, with a branch, tag or commit behind a `#` or without.
`dartc <command> --help` lists the options of each, and `dartc --version` shows
the version.

dartc ends with 0 if all went well, 1 if the program has an error, and 64 if the
command line has one.

| Option | Purpose |
| --- | --- |
| `-o <path>` | Set the output path, which a library needs. Also `--output`. |
| `--emit <kind>` | Select `exe`, `object`, `static` or `shared`. Defaults to `exe`. |
| `--header <path>` | Write C/C++ declarations for native exports. |
| `--isolate-per-thread` | Give each thread that calls a library an [isolate of its own](#isolates-of-libraries), so that they run at the same time and share no variables. |
| `-D<name>=<value>` | Declare a value for `fromEnvironment`. Also `--define`. |
| `--enable-asserts` | Check assertions. |
| `--no-optimize` | Compile in less time to a slower program. |
| `--symbols` | Keep the names of functions, which profilers and debuggers show. |
| `-S <path>` | Write the files and lines of calls to this file, and have stack traces tell [where each call is](#lines-of-a-built-program). Also `--save-debugging-info`. |
| `--threads <number>` | Set the most threads that share [independent work](#native-parallelism) of the program and its garbage collections, `1` for none beside its own. Without it, the work and the CPUs available at run time decide. |
| `--split` | Write the libraries that the program imports deferred to files in `<output>.features`, which it loads when `loadLibrary()` is called. A missing file makes that fail with a `DeferredLoadException` until it is there. `manifest.json` lists the files of each feature. For executables. |
| `--asset <id>=<supply>` | Supply a dynamic library file, a [static library or object](#static-libraries-of-c) that becomes part of the program, `system:<name>` for a library the system loads by name, or `process` for symbols in the running process. Repeat once per ID. A duplicate ID is an error. |
| `--no-hooks` | Run no build hooks. By default dartc compiles and runs the `hook/build.dart` of every package the program depends on, as `dart run` does, with no Dart SDK, and places or links the code assets they supply; `--asset` wins for the same ID. |
| `--report-assets` | Report the build hooks that ran or were reused, and each code asset ID the executable references and where it is found. |
| `--no-libc` | Fail if the result would need [the C library of Linux](#the-c-library-of-linux), and tell what needs it. |
| `--target <target>` | Select an output platform. Defaults to the host. |
| `--diagnostics <format>` | Print errors as `text`, the default, or as `json`: an object on each line of the error output with `path`, `line`, `column`, `message`, the `text` of the line and the `length` of the part that is wrong. An error without a place has only `message`. A note, which does not stop the build, has a `severity` of `note`. |
| `--timings` | Print how long each part of the build took. |

### Packages at run time

`dartc run` and `dartc test` tell a program where its packages are. One that was
built does not know where that was, so it finds no package by itself. A tool that
needs the files of packages gets their configuration at run time:

```sh
DARTC_PACKAGE_CONFIG=.dart_tool/package_config.json ./tool
```

`Isolate.packageConfig` is then this file, and `Isolate.resolvePackageUri` finds
files of the packages that it names. A relative path starts at the current
directory. The roots of the packages in the file start at the file. Without the
variable both give `null` for all packages.

A test file of `package:test` runs its tests when it is compiled as a program,
as in `dartc build test/my_test.dart -o my_test`. The command of that package compiles
too, but it cannot run test files: it needs the compiler of the Dart SDK, which
it looks for beside its own executable.

### Code assets

```sh
dartc build bin/server.dart -o out/server --no-hooks --report-assets \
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

[`@Native`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/ffi.dart#L2726-L2763) uses its explicit
`assetId`, then the library's `@DefaultAsset`, then its URI. Without a supply
the symbol is looked up in the process. A symbol absent from a successfully
loaded library can also [resolve there](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/ffi.dart#L2683-L2691).
[`DynamicLibrary.codeAsset(id)`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/dynamic_library.dart#L37-L51)
requires a supplied ID. Each open has its own lifetime. Closing one handle
leaves other handles to the same library usable.

A constant ID selects just its supply. A command
argument can name any supply, so all of them are placed. A native function
resolves its symbol at the first call and reuses the address. Use
`--report-assets` to see placement. If
neither API is reachable, unused supplies leave the executable bytes
unchanged.

### Static libraries of C

```sh
dartc build bin/app.dart -o app --asset package:app/src/sqlite.dart=libsqlite3.a
```

A static library or an object becomes part of a program, which
then needs no file beside it. dartc knows one by its contents, and links it itself.
It takes only the objects of the library that the program's `@Native` functions
and variables need, and calls them without a lookup. A name that the library lacks
is an error of the build. Code that the library needs from another one is found if
that one is an asset too, under any ID. What no asset has is left to the C library
of macOS or Linux, so a name that it lacks as well stops the program at its start.

Two assets can define the same name, and each uses its own. On Linux, compile
code with `-fPIC` or `-fPIE`, one of which is the default of most compilers.
Code for ARM64 from GCC that uses atomic operations needs `-mno-outline-atomics`.
On Linux the program needs [the glibc of the system](#the-c-library-of-linux) once
the code of C calls it.

For Windows, dartc knows the functions of its C library, `ucrtbase.dll`, and the most
used ones of other DLLs. Any other name is an error of the build. If a DLL has it,
add the import library of that DLL as one more asset, made by `lib.exe` or
`llvm-lib`, as those of GCC have another format. Code of each compiler for
Windows works, but GCC needs parts of its own libraries for some functions, such as
`libmingwex.a`. The program needs Windows 10 or later, where the C library is
part of the system. Compile code for it without `/GL`. Functions compiled with `/GS`
check their stack when they return, but not when an exception or `longjmp` leaves them.

The build refuses what would not work: functions that run by themselves before
`main`, which libraries of C++ and Objective-C have, thread-local variables,
`atexit`, and a library that defines `malloc` or `free`. For those, supply a dynamic
library. So do for `DynamicLibrary.codeAsset`, which needs a file to open.

### The C library of Linux

A program for Linux has no C library unless something in it asks for one: an
`@Native` function that no asset supplies, `DynamicLibrary`, a dynamic library,
or a static one that calls it. If the source does not name a library, `dartc build`
tells which functions those are:

```text
bin/app.dart:4:14: note: the program needs the C library of the system for getpid
```

With `--no-libc` all of them are errors, and so is a library that would
need it. In the Dart API, use `CompileOptions(libc: false)`. Other systems
always have a C library, so this changes nothing for them.

`malloc`, `calloc` and `free` alone do not count, so the allocators of
`package:ffi` need none. In such a program they are those of dartc. Where
anything else brings the C library, all three are from there, as either side can
free what the other one allocated. In a library they always are, for the same reason.

### Native parallelism

A program shares independent work among native threads by itself, on every
target. It starts one only when the compiler proved that the work is independent
and there is enough of it: calls of functions that only compute with numbers,
and long loops that compute with typed data. The CPUs that are free at run time
decide how many threads there are. A program without such work has no code for
threads. The result is always the same as on one thread.

On Linux and macOS up to four threads also look for the objects that are still
in use, while the program waits for its garbage collector. They start when a heap
has 8 MB or more and that collection has enough to look at. The code for this
takes about 3.5 KB, so only a program with at least 128 KB of machine code has it
by itself. To give it to a smaller program with a large heap, name a number, such
as `--threads 4`.

`--threads <number>` sets a limit, the calling thread among them. With
`--threads 1` each isolate does all of its work itself. That fits a process
that may only use one CPU, since dartc does not read the CPU time quota of a
container. In the Dart API, use `CompileOptions(threads: 1)`. The limit also
holds for the build hooks of the program, but not for the work of dartc.

Explicit Dart isolates and the event loop retain their own semantics.
[Eligible work and scheduling](ARCHITECTURE.md#native-parallelism) ·
[Native measurements](bench/parallel.md)

Programs bring their own TLS, [`package:tls`](pub/tls), which
[has had no outside audit](pub/tls/SECURITY.md). It speaks TLS 1.3 and 1.2 in the
same way on every system, so programs need no OpenSSL, and those for Linux need no
library at all. macOS, iOS and Windows are asked whether they trust a certificate,
unless the program names its own roots. Keys can be of RSA, P-256 and P-384.

The exit code is 0 if the output was written, 1 if the program cannot be compiled, and 64 if the command is wrong.

</details>

<a name="documentation"></a>

## 📚 Documentation

- [Compiler architecture](https://github.com/medz/dartc/blob/main/ARCHITECTURE.md).
- [Compiler API](https://github.com/medz/dartc/blob/main/pub/dartc/lib/compiler.dart): compile from Dart.
- [Interfaces of the `dart:` libraries](https://github.com/dart-lang/sdk/tree/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib).
- [Benchmarks](https://github.com/medz/dartc/tree/main/bench).

## 🤝 Contributing

A small reproducer is one of the most useful contributions you can make. When [reporting a compiler issue](https://github.com/medz/dartc/issues/new/choose), include the source, compiler release or commit, target platform, command and expected result.

[CONTRIBUTING.md](https://github.com/medz/dartc/blob/main/CONTRIBUTING.md) explains how to set up a checkout, run the tests and send a change. Report vulnerabilities [privately](https://github.com/medz/dartc/blob/main/SECURITY.md).

<details>
<summary><strong>Build dartc from a checkout</strong></summary>

[Set up the checkout](https://github.com/medz/dartc/blob/main/CONTRIBUTING.md#set-up-a-checkout)
first. The official `dart` can run the compiler of the checkout, which then
builds itself. No earlier dartc is needed.

```sh
dart tool/build.dart --checkout="$PWD"
build/dartc --help
```

The latest release builds it without the Dart SDK. `tool/packages.dart` fetches
the packages that `pubspec.lock` names, with `curl`, `tar` and `sha256sum`, as
`dart pub get` would.

```sh
seed=/absolute/path/to/dartc
mkdir -p build
"$seed" tool/packages.dart --no-hooks -o build/packages && build/packages
"$seed" tool/build.dart --no-hooks -o build/dartc-build
build/dartc-build --checkout="$PWD" --with="$seed"
```

A relative seed path starts at the directory of the caller, a relative output
path at the checkout.

Pass `--release` to have the new compiler build the standalone releases and
shared compiler libraries for every system that runs dartc, or
`--release=windows-x64` for one of them. The build writes the shared libraries
to `pub/dartc/native/` and the executables under `build/standalone/`. It uses
`xz` to write the archives with fixed tar metadata. A `.gz` beside each holds
the executable alone, which a Dart program can unpack. The accompanying JSON
records the archive SHA-256 and the build ID and SHA-256 of each binary. Pub
packaging, testing and publishing remain separate from the native build.

```sh
dart tool/build.dart --checkout="$PWD" --release
(cd pub/dartc && dart test)
dart pub -C pub/dartc publish --dry-run
```

To check the compiler, have it rebuild the same checkout. The bytes are the
same whether the official `dart` or dartc runs it:

```sh
dart tool/build.dart --checkout="$PWD" --with=build/dartc build/dartc-2
cmp build/dartc build/dartc-2
```

</details>

---

<div align="center">

[Releases](https://github.com/medz/dartc/releases/latest) · [Release notes](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [GitHub Issues](https://github.com/medz/dartc/issues) · [MIT license](LICENSE)

</div>
