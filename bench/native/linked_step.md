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

The baseline is the default compiler built from the parent revision in the size table. The candidate uses `--experimental-ssa` with MIR optimization on. Each round runs the baseline twice and the candidate once in seeded random order. A/B is the median paired elapsed-time change and A/A is the median absolute change between baseline repeats. Times include process launch and write to `/dev/null`. The runner checks complete stdout, stderr and exit status separately in all three compiler modes. Peak RSS comes from Darwin `wait4`. [Measurement driver and workload source](../compiler/measure_linked_step.py)

| Workload | Before | MIR on | Paired A/B | A/A | Peak RSS before → after |
| --- | ---: | ---: | ---: | ---: | ---: |
| Original, zero args | 2.113 ms | 2.064 ms | −2.2% | 5.3% | 1.72 → 1.58 MiB |
| Original, three args | 2.023 ms | 2.003 ms | −2.1% | 3.1% | 1.77 → 1.58 MiB |
| 8,192 integer lines, 17 args | 8.168 ms | 8.043 ms | −2.2% | 1.1% | 2.06 → 1.58 MiB |
| 512 UTF-8 lines, 1,034 bytes each before LF | 3.563 ms | 2.831 ms | −21.0% | 3.1% | 1.77 → 1.58 MiB |

Startup differences fall within repeat noise. The integer stream was faster in 37 of 40 pairs. A separate profile of the integer stream at recursion depth 22 recorded 634 of 851 samples in `write`. The long-line workload improved in all 40 pairs. Each line repeats `树🌲abc` 103 times and appends a space followed by `END`. The output service can send the existing UTF-8 view and newline with one `writev` without copying the long string. [Integer stream](linked_step_stream.dart)

Compiling the original program through the standalone CLI took a median 699.9 ms and 220.5 MiB peak RSS on the parent, and 374.7 ms and 171.3 MiB on the candidate (nine paired rounds). A single self-build of the entire compiler on the parent took 52.5 s and produced 15,448,950 B. The updated compiler took 52.9 s and produced 15,563,862 B.

The `pub/` measurement starts after the application and the required `dart:core` ASTs are resolved. It includes MIR construction through signing the final bytes. Twelve fresh Dart SDK AOT processes per mode produced identical files to the CLI. Median generation took **1.123 ms with MIR off** and **1.314 ms with MIR on**. Median observed peak RSS was 164.7 and 165.1 MiB respectively, including the resident analyzer. Growth over phase entry was 64 and 336 KiB. The sampler uses a new OS high-water mark when available and samples at a requested interval of 250 µs otherwise. [Executable phase probe](../compiler/linked_step.dart) · [RSS sampler](../compiler/phase.py)

## Reproduce

Run from the workspace root on Apple Silicon with Dart SDK 3.14 and Xcode command-line tools. Set `DART_SDK` to the SDK directory that contains `bin/dart`. Build both standalone compilers using the same SDK.

```sh
export PATH="$DART_SDK/bin:$PATH"
out=$(mktemp -d)
build_revision() {
  mkdir "$out/$2"
  git archive "$1" | tar -xf - -C "$out/$2"
  (cd "$out/$2" && dart pub get && dart run patchwork apply analyzer && dart run tool/build.dart)
}
build_revision e235c3e1cd8d4239e97acdcd4dceab93032dd4dc parent
dart pub get
dart run patchwork apply analyzer
dart run tool/build.dart
stat -f '%N %z bytes' "$out/parent/build/dartc" build/dartc
python3 -B bench/compiler/measure_linked_step.py "$out/parent/build/dartc" build/dartc "$DART_SDK" \
  --raw build/linked-step-samples.json
```

The runner times 40 rounds for each executable workload and nine for the CLI. It alternates the MIR mode order across 12 rounds of the AOT phase probe and compares every signed image with its CLI counterpart. The JSON preserves individual samples in execution order.

To inspect the four image columns and the C control, continue in the same shell.

```sh
src=test/driver/linked_step.dart
build_revision 0df912a9869d12c74be67c833042a49e4c972010 baseline246
"$out/baseline246/build/dartc" "$src" --target=macos-arm64 -o build/step-246
"$out/parent/build/dartc" "$src" --target=macos-arm64 -o build/step-parent
build/dartc "$src" --experimental-ssa --target=macos-arm64 --no-simplify-mir -o build/step-off
build/dartc "$src" --experimental-ssa --target=macos-arm64 -o build/step-on
for exe in build/step-246 build/step-parent build/step-off build/step-on; do
  "$exe" && "$exe" one two three
  stat -f '%z bytes' "$exe"
  size -m "$exe"
  otool -l "$exe"
  xcrun dyld_info -imports "$exe"
  codesign --verify "$exe"
done
build/dartc "$src" --experimental-ssa --no-simplify-mir --symbols -o build/step-named
otool -tvV build/step-named
mkdir "$out/chained" "$out/default"
xcrun clang -arch arm64 -mmacosx-version-min=11.0 -O2 -fwrapv \
  -Wl,-dead_strip,-S,-x,-fixup_chains bench/native/linked_step.c -o "$out/chained/step"
xcrun clang -arch arm64 -mmacosx-version-min=11.0 -O2 -fwrapv \
  -Wl,-dead_strip,-S,-x bench/native/linked_step.c -o "$out/default/step"
stat -f '%N %z bytes' "$out/chained/step" "$out/default/step"
```

To profile the integer stream, increase the recursion depth so the process runs throughout sampling.

```sh
sed 's/, 13);/, 22);/' bench/native/linked_step_stream.dart > "$out/profile.dart"
build/dartc "$out/profile.dart" --experimental-ssa -o "$out/profile"
"$out/profile" a b c d e f g h i j k l m n o p q >/dev/null &
pid=$!
sample "$pid" 1 1 -file "$out/stacks.txt"
wait "$pid"
```
