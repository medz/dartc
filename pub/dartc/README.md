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

`dart pub global activate` does not run the build hook that bundles the compiler, so dartc cannot be installed that way.

To use the version resolved by your project:

```sh
dart pub add dartc
dart run dartc build hello.dart -o hello
./hello
```

This package requires Dart SDK 3.14 or later in the 3.x series. It includes the
compiler library for macOS, Linux and Windows, each on ARM64 and x64. Output
executables do not require the Dart SDK.

## Compile from Dart

```dart
import 'package:dartc/compiler.dart';

Future<void> main() async {
  final bytes = await compileProgram('hello.dart');
  writeProgram(bytes, 'hello');
}
```

The command and these functions build for the machine that they run on. For
another one, name it, as in `CompileOptions(target: .linuxX64)`.

Use `compileLibrary` for object files and libraries. For functions that a
native caller can use, import `package:dartc/interop.dart` and annotate them with
`@Export`. For a shared library of Windows, it also gives the import library that
linkers need, as `linkedNames`.

See the [examples and command reference](https://github.com/medz/dartc#your-first-program)
and the [current limits](https://github.com/medz/dartc#know-what-to-expect).
To use dartc without the Dart SDK, download a standalone compiler from the
[GitHub releases](https://github.com/medz/dartc/releases).
