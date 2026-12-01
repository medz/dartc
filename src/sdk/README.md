# SDK sources

What programs are compiled with besides their own sources. Nothing here has to be installed or downloaded.

| Directory | Contents |
| --- | --- |
| `std/` | The unmodified official SDK sources for native targets, with their license, version and commit. |
| `native/` | What completes them for native programs. Each directory patches the library it is named after; directories in it are for one system only. |

The runtime is in `src/lib/src/heap`, as the library `dart:_heap`.

The compiler merges the official patches for native programs into `std/`, then those in `native/`, in memory (`src/lib/src/source/patch.dart`). The development driver reads these files. Both standalone and shared compiler builds embed them.

To update the SDK, copy the new upstream snapshot into `std/`, omitting the platform directories excluded by `readSdkFiles` in `src/lib/src/source/sdk_files.dart`. Update the version in `test/source/sdk_test.dart`.
