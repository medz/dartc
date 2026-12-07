# Linking `print(step(args.length, -1))` on macOS ARM64

The self-built CLI compiles the complete Dart program into a signed executable. With MIR optimization off and on, it prints `-1\n` with no arguments and `2\n` with three. All four executions return 0 with empty stderr. The language specifies the argument to `main`. The public library specifies string conversion, the final line feed and native stdout. [Program](../../test/driver/linked_step.dart) · [Language entry point](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20974-L20979) · [Public `print` declaration](../../src/sdk/std/lib/core/print.dart)

## What the program retains

The existing CLI loads the SDK and resolves the source with the analyzer. From the resolved AST onwards `pub/` compiles `main`, `step` and the pinned Dart body of `core.print`. A closed MIR use check establishes that the only observation of the argument list is its length. The Darwin entry can supply that count. The public `print` function interpolates the integer and selects its output callback. With no reachable callback setter, MIR can remove the unused arm. The optimized image imports `write`, `__error`, `poll` and `errc` from libSystem. On a full nonblocking stdout it waits for writability and resumes at the first unwritten byte. A permanent error reports the OS diagnostic and exits unsuccessfully. The unoptimized image also imports `memcpy` and `writev` for the general output path. [Driver](../../pub/dartc_driver/lib/dartc_driver.dart) · [Darwin entry](../../pub/dartc_macos/lib/dartc_macos.dart) · [Console sink](../../pub/dartc_macos/lib/src/console.dart)

The linker resolves `main`'s call to `step` at `0x100000334` to the local definition at `0x10000034c`. The resulting ARM64 word is `0x94000006`. The following instruction calls the ordinary Dart `print` function. The optimized `step` is 12 bytes (`adds`, `csel`, `ret`), down from 20 bytes with MIR off. The two other C exports in `integer_steps.dart` are unreachable. Making entry into the old translator, lowering, emitter and Mach-O writer throw produced byte-identical executables to the self-built CLI. In a separate test, changing only the resolved SDK body to install a Dart callback changed the output to `changed\n2\n`. [Linker](../../pub/dartc_linker/lib/dartc_linker.dart) · [Native tests](../../test/driver/linked_step_test.dart)

## Image size

Apple M3 Max, macOS 27.2.1. Each column uses the same source, target, signing identifier and stripped output. The parent column uses the default compiler before #279. [#246 revision](https://github.com/medz/dartc/commit/0df912a9869d12c74be67c833042a49e4c972010) · [Parent revision](https://github.com/medz/dartc/commit/e235c3e1cd8d4239e97acdcd4dceab93032dd4dc)

| File bytes | #246 | Parent | `pub/` MIR off | `pub/` MIR on |
| --- | ---: | ---: | ---: | ---: |
| Mach-O header and load commands | 1,088 | 1,088 | 776 | 776 |
| Instructions, excluding import stubs | 65,976 | 67,580 | 812 | 556 |
| Import stubs | 120 | 132 | 72 | 48 |
| Constant tables and read-only objects | 27,572 | 27,540 | 0 | 0 |
| Import slots | 80 | 88 | 48 | 32 |
| dyld chained fixups | 240 | 256 | 152 | 128 |
| Code signature | 349 | 381 | 221 | 221 |
| Alignment and page padding | 3,468 | 18,260 | 31,068 | 31,356 |
| **Whole executable** | **98,893** | **115,325** | **33,149** | **33,117** |

The optimized file is 32.34 KiB. Handling stdout backpressure and permanent errors added 100 B of text including two import stubs, and 16 B to the complete optimized file. Its `__TEXT` and `__DATA_CONST` each occupy one 16 KiB file page, followed by `__LINKEDIT`. Removing the old startup, heap and dispatch tables saves 82,208 B against the parent. The equivalent Apple Clang `-O2` build with chained fixups is 33,432 B with 60 B of application instructions and a 12 B import stub. C delegates decimal formatting to `printf`. Using the same deployment target with Clang's default binding layout gives 49,928 B. [C source](linked_step.c)

## Execution and compiler cost

Each row uses 40 interleaved rounds. A/B is the median of each paired elapsed-time change. A/A is the median absolute difference between two runs of the same baseline. Times include process launch, with stdout directed to `/dev/null`. The programs' full output was checked separately. The execution baseline is the pre-integration mixed executable, which still reaches the old startup and printing code. Peak RSS comes from Darwin `wait4`.

| Workload | Before | MIR on | Paired A/B | A/A | Peak RSS before → after |
| --- | ---: | ---: | ---: | ---: | ---: |
| Original, zero args | 2.163 ms | 2.104 ms | −3.1% | 7.0% | 1.72 → 1.58 MiB |
| Original, three args | 2.207 ms | 2.125 ms | −4.9% | 5.7% | 1.77 → 1.58 MiB |
| 8,192 integer lines, 17 args | 9.132 ms | 8.995 ms | −1.0% | 2.7% | 2.06 → 1.58 MiB |
| 512 UTF-8 lines, 1,034 bytes each before LF | 3.448 ms | 2.673 ms | −22.5% | 4.0% | 1.77 → 1.58 MiB |

Both single-line startup and the integer stream fall within the repeat noise. The long-line workload improved in all 40 pairs. A separate profile of the same source at greater depth recorded 634 of 851 samples in `write`. The long-line control repeats `树🌲abc` 103 times and appends ` END` per line. The output service can send the existing UTF-8 view and newline with one `writev` without copying the long string. [Integer stream](linked_step_stream.dart)

Compiling the original program through the standalone CLI took a median 768 ms and 220.8 MiB peak RSS before print integration, versus 414 ms and 171.4 MiB afterwards (nine paired rounds). A single self-build of the entire compiler on the parent took 52.5 s and produced 15,448,950 B. The updated compiler took 52.9 s and produced 15,563,862 B.

The `pub/` measurement starts after the application and the required `dart:core` ASTs are resolved. It includes MIR construction through the final signed bytes. Twelve fresh Dart SDK AOT processes per mode produced identical files to the CLI. Median generation took **1.14 ms with MIR off** and **1.37 ms with MIR on**. Observed process RSS during generation peaked at 167.09 / 167.42 MiB, including the resident analyzer. Growth over phase entry was 64 / 336 KiB. The sampler uses a new OS high-water mark when available and samples the short interval otherwise. An earlier control that included lazy core AST loading measured about 91 ms in either mode. [Sampling method](../compiler/measure_workers.py)

## Reproduce

```sh
dart run tool/build.dart
src=test/driver/linked_step.dart
build/dartc "$src" --experimental-ssa --target=macos-arm64 --no-simplify-mir -o build/step-off
build/dartc "$src" --experimental-ssa --target=macos-arm64 -o build/step-on
for exe in build/step-off build/step-on; do
  "$exe" && "$exe" one two three
  stat -f '%z bytes' "$exe"
  size -m "$exe"
  xcrun dyld_info -imports "$exe"
  codesign --verify "$exe"
done
build/dartc "$src" --experimental-ssa --symbols -o build/step-named
otool -tvV build/step-named
xcrun clang -arch arm64 -mmacosx-version-min=11.0 -O2 -fwrapv \
  -Wl,-dead_strip,-S,-x,-fixup_chains bench/native/linked_step.c -o build/step-c
build/dartc bench/native/linked_step_stream.dart --experimental-ssa -o build/step-stream
/usr/bin/time -l build/step-stream a b c d e f g h i j k l m n o p q >/dev/null
dart test test/driver/linked_step_test.dart
```
