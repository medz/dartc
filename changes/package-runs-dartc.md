### ⚠️ Breaking changes

- **`package:dartc` starts the `dartc` of its version instead of bringing a compiler library.** It takes the one that the install scripts installed, or downloads it once and checks its SHA-256. `DARTC` names another one, and `DARTC_MIRROR` a server for machines that cannot reach GitHub. The package has no build hook and no dependencies anymore, so programs that only use `package:dartc/ffi.dart` build no compiler into their bundle, and `dart pub global activate dartc` works.
- **The functions of `package:dartc/compiler.dart` write files, as the command does.** They also run build hooks now.

  | Before | Now |
  | --- | --- |
  | `writeProgram(await compileProgram(path, options), output)` | `await compileProgram(path, output, options)` |
  | `await compileLibrary(path, kind, name: output)` and `writeLibrary` | `await compileLibrary(path, kind, output)` |
  | `library.bytes` | The file `output` |
  | `library.linkedNames` | The file `library.importLibrary` |
  | `Kernel`, `target.kernel`, `CompileOptions(collectsAlways: …)` | Removed: `target.system` tells the system |
  | `FileSystemException`, `StateError` | `ProcessException`, with what dartc tells |
