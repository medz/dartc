# Integer bindings at a C export

The workload is the original `test/driver/integer_calls.dart` and its C caller. The Linux x64 standalone compiler cross-generates a macOS ARM64 object and static archive. On both revisions the CLI omits `--experimental-ssa` for the default measurements. The SSA rows supply it explicitly. The off column adds `--no-simplify-mir`. Each archive uses the basename `integer_calls.a`.

| macOS ARM64 build | Object, MIR on / off (B) | Static archive, MIR on / off (B) |
| --- | ---: | ---: |
| Main `936ec504`, default | 116,768 / 116,768 | 117,048 / 117,048 |
| Per-isolate bindings, default | 116,768 / 116,768 | 117,048 / 117,048 |
| Main `936ec504`, explicit SSA | 116,808 / 116,888 | 117,048 / 117,048 |
| Per-isolate bindings, explicit SSA | 1,200 / 1,248 | 1,480 / 1,528 |

The default object, archive and generated C headers each match main byte for byte. Main accepted the experimental object path and used the existing backend for static archives. The new explicit SSA path also packages the owned object in the archive. Its text occupies 352 / 396 B, its 72 B of writable data hold the counter and recursive mutex, and its only undefined symbols are `_pthread_mutex_lock` and `_pthread_mutex_unlock`. The remaining 776 / 780 B cover the Mach-O headers, alignment, relocations, symbols and strings. The original C caller checks overflow, eight observed calls and a negative Int32 result.

Issue #283 records an earlier optimized object of 111,968 B and a sequential C control of 824 B. The archived Apple Silicon run used a separate 1,064 B C build. Native Apple Silicon validation reported 35/35 at `525da2b`. The measurements in the table are Linux cross-generation. [Original measurements](https://github.com/medz/dartc/issues/283) · [Default-backend rollout](https://github.com/medz/dartc/issues/273)

The stateless `integer_forwarding` fixture recursively swaps its arguments. The conservative termination check leaves recursion unproven, so its explicit SSA export acquires the C admission lock even without a binding. Its object grows from 520 / 600 to 904 / 992 B. The eight-register signed ABI fixture has a recursive sibling export and uses 1,032 B in either mode.

## Reproduce

With Dart SDK 3.14.0, run these commands in each checkout to compare complete objects, archives and public C headers. The `linked_step` executable can also be cross-built on Linux. Its default and explicit SSA artifacts with symbols match their respective main artifacts in both MIR modes.

```sh
dart pub get
dart run patchwork apply analyzer
dart run tool/build.dart
emit() {
  dest=$1
  shift
  mkdir -p "$dest"
  build/dartc test/driver/integer_calls.dart --target=macos-arm64 --kind=object "$@" --header "$dest/object.h" -o "$dest/integer_calls.o"
  build/dartc test/driver/integer_calls.dart --target=macos-arm64 --kind=static "$@" --header "$dest/static.h" -o "$dest/integer_calls.a"
  cmp "$dest/object.h" "$dest/static.h"
  wc -c "$dest/integer_calls.o" "$dest/integer_calls.a"
}
emit build/default/on
emit build/default/off --no-simplify-mir
emit build/ssa/on --experimental-ssa
emit build/ssa/off --experimental-ssa --no-simplify-mir
dart test --concurrency=1 test/driver/integer_object_contract_test.dart test/driver/integer_initializer_test.dart
```

The cross-platform tests check default backend selection, require the named SSA bodies for both explicit library formats, and reject legacy generation for pure integer exports. A mixed catching export must enter the existing compiler while its integer siblings remain owned. A throwing initializer reached through a closure is accepted by the default compiler and diagnosed by explicit SSA. An unreachable initializer compiles in either MIR mode.

On Apple Silicon, run the native C callers, static linking, reentry, host contention, event drain, separate isolate bindings and the existing experimental executable tests on the commit under review.

```sh
dart test --concurrency=1 test/driver/integer_calls_test.dart test/driver/isolate_bindings_test.dart test/driver/linked_step_test.dart test/driver/library_test.dart
```

Linux x64 native checks cover both library formats of `integer_calls`, lazy and self-referential initializers, mixed host admission, exceptions, event drain, eight signed arguments and separate spawned isolates. These native executions use the Linux backend. The Linux x64 standalone compiler built with `tool/build.dart` in 118.2 s and occupied 17,010,704 B. The earlier main control on this runner reported 126.8 s and 16,959,904 B. Each is a single observation.
