# Integer bindings at a C export

The fixture is the original `test/driver/integer_calls.dart` and its original C caller at `936ec504`. On Linux x64 the standalone compiler built from source generated these macOS ARM64 objects. The only CLI option that differs between the columns is `--no-simplify-mir`.

| Compiler | MIR on, bytes | MIR off, bytes | Text on / off, bytes |
| --- | ---: | ---: | ---: |
| 936ec504, experimental SSA with mixed legacy code | 116,808 | 116,888 | 53,748 / 53,792 |
| Per-isolate bindings, fully owned by SSA | 1,200 | 1,248 | 352 / 396 |

The new object has 72 bytes of writable data for the 8-byte counter and the 64-byte Darwin recursive mutex. The remaining 776 / 780 bytes cover Mach-O headers, alignment, relocations, symbols and strings. The two undefined symbols are `_pthread_mutex_lock` and `_pthread_mutex_unlock`. The object and archive entry paths write the same C header. The C caller exercises overflow, eight observed calls and the negative Int32 result.

Issue #283 records an earlier optimized object of 111,968 bytes and a sequential C control of 824 bytes. The archived Apple Silicon run used another C build that emitted 1,064 bytes. The current Linux run cross-emitted the 1,200 / 1,248-byte objects with the same SHA-256 as the archived objects. Native Darwin call behavior for the complete current change still needs an Apple Silicon run. [Prior comparison and program](https://github.com/medz/dartc/issues/283)

The stateless `integer_forwarding` fixture recursively swaps its arguments. The conservative termination check leaves recursion unproven, so an export acquires the same C admission lock even without a binding. Its object grows from 520 / 600 to 904 / 992 bytes. The eight-register signed ABI fixture adds a recursive sibling export and is 1,032 bytes in either mode. The standalone `integer_steps` and `integer_sign` fixtures retain their previous sizes.

## Reproduce

```sh
dart pub get
dart run patchwork apply analyzer
dart run tool/build.dart
build/dartc test/driver/integer_calls.dart --target=macos-arm64 --kind=object --header build/integer_calls.h -o build/on.o
build/dartc test/driver/integer_calls.dart --target=macos-arm64 --kind=object --no-simplify-mir -o build/off.o
wc -c build/on.o build/off.o
dart test test/driver/integer_object_contract_test.dart test/driver/integer_initializer_test.dart
```

The cross-platform contract tests require emitted SSA bodies and reject entry into legacy code generation. They also turn off **all** optional optimizations in the unoptimized API build, check closure-mediated reads of a throwing initializer through both executable and exported-object entry points, and accept an unreachable initializer. On Apple Silicon run the C callers, same-thread recursive entry, blocked host thread, event drain and spawned-isolate tests with this command.

```sh
dart test test/driver/integer_calls_test.dart test/driver/isolate_bindings_test.dart
```

On the Linux x64 host the native CLI also produced runnable Linux objects for the original C caller, lazy and self-referential initializers, mixed host admission, exceptions, event drain and eight signed arguments. The spawned-isolate executable printed independent child values in both runs. Those executions use the Linux backend. For the native Linux compiler itself, a single VM-driven `tool/build.dart` run measured 126.8 s / 16,959,904 bytes on main and 128.2 s / 17,010,192 bytes after this change on the shared runner.
