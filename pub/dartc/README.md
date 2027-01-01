# dartc

Compile Dart to native executables, object files and C-compatible libraries.
The compiler, assembler and linker are written in Dart. Building native
outputs does not require a separate C compiler or linker.

## Compile and run a program

Save this as `hello.dart` in a Dart project:

```dart
void main() => print('Hello from dartc!');
```

```sh
dart install dartc
dartc build hello.dart -o hello
```

To use the version resolved by your project:

```sh
dart pub add dartc
dart run dartc build hello.dart -o hello
./hello
```

This package requires Dart SDK 3.14 or later in the 3.x series. Output
executables do not require it.

The package holds no compiler. It starts the `dartc` of its own version, for
macOS, Linux and Windows, each on ARM64 and x64:

1. the one that `DARTC` names, whatever its version,
2. the one that the [install scripts](https://github.com/medz/dartc#install) put in
   `~/.dartc`, or in `DARTC_INSTALL`,
3. the one that it downloaded before, or downloads now from the release on GitHub.
   The package knows the SHA-256 of the file. It keeps the program in the cache
   directory of dartc, which `DARTC_CACHE` names.

`DARTC_MIRROR` replaces `https://github.com/medz/dartc/releases/download` for
machines that cannot reach GitHub. With `DARTC`, nothing is downloaded.

## Compile from Dart

```dart
import 'package:dartc/compiler.dart';

Future<void> main() async {
  await compileProgram('hello.dart', 'hello');
}
```

The command and these functions build for the machine that they run on. For
another one, name it, as in `CompileOptions(target: .linuxX64)`.

Use `compileLibrary` for object files and libraries. It gives the declarations for
C. For functions that a native caller can use, import `package:dartc/ffi.dart` and
annotate them with `@Export`. For a shared library of Windows, it also writes the
import library that linkers need, and tells where, as `importLibrary`.

A `CompileFailure` holds what is wrong with the source.

See the [examples and command reference](https://github.com/medz/dartc#your-first-program)
and the [current limits](https://github.com/medz/dartc#know-what-to-expect).
To use dartc without the Dart SDK, download a standalone compiler from the
[GitHub releases](https://github.com/medz/dartc/releases).
