# Integer calls on macOS ARM64

`test/driver/integer_steps.dart` exports `identity`, `step` and `callStep` at three distinct C entry addresses. A driver contract requires all three bodies from `pub/` and refuses legacy code. With library MIR optimization enabled, dartc produces the same 424-byte object as the handwritten inline control, byte for byte. Linking each object with the same C caller also produces identical signed executables.

`step(x, y)` returns the wrapped sum unless it is negative. `callStep(x, y)` calls `step(identity(x), y)`. Each now has this 12-byte body, and `identity` is a 4-byte return.

```asm
adds x0, x0, x1
csel x0, x1, x0, mi
ret
```

The language defines `+` and `<` as operator invocations and evaluates call arguments in source order. On this native Int64 path the sum wraps to 64 bits. N gives its sign even when signed addition overflows. The library pass uses a parameter in place of a projection call while preserving the instructions that evaluate every argument. A small leaf returned directly from the same library can supply the caller's body. The original library MIR supplies the candidates, and reachability follows the calls that survive. [Operators](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16516-L16654) · [Argument evaluation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13045-L13057) · [int declaration](../../../../src/sdk/std/lib/core/int.dart) · [Library MIR, #280](https://github.com/medz/dartc/issues/280)

## Retained bytes

Each cell gives whole-file bytes / `__text` bytes. All three stages use the same fixtures on Apple Silicon with Dart 3.14.0, Apple Clang 21 and Apple ld. The C caller was built once with `clang -Oz`. Each linked file was dead-stripped, stripped of symbols and ad-hoc signed with the same basename.

| Artifact | #284 baseline | Sign selection and tail calls | Library MIR |
| --- | ---: | ---: | ---: |
| Pure object, optional MIR passes off | 472 / 76 | 464 / 68 | 464 / 68 |
| Pure object, optimized | 464 / 68 | 456 / 60 | **424 / 28** |
| Pure object in the three-export C caller | 33,488 / 256 | 33,488 / 248 | 33,488 / 216 |
| Mixed `integer_calls` object, optimized | 116,368 / 53,508 | 116,336 / 53,480 | 116,256 / 53,444 |
| Mixed object in its C caller | 116,672 / 53,764 | 116,672 / 53,736 | 116,672 / 53,700 |

The pure object spends 396 B on its Mach-O header and load commands (312 B), alignment (4 B), symbols (48 B) and strings (32 B). In the mixed object, the emitted `pub/` bodies go from 64 to 28 B with library optimization. The private identity helper becomes unreachable. The preceding 53,412 B of legacy instructions and the following 4 B memmove stub compare byte for byte. The linked files stay in the same segment layout. Over twelve runs on eight correctness inputs, the pure C caller's median peak RSS was 1.75 MiB before and after. The mixed caller measured 1,856 KiB for both. A previous signing control showed a one-page variation for the same mixed binary.

Both a `step`-only C caller and a `callStep`-only caller still retain all three exports under `-dead_strip`. They occupy one indivisible text section. The ordinary Markdown executable still uses the existing pipeline. The old and new compilers produced the same 1,166,186-byte file, which rendered the same 59,532 output bytes for the changelog. [Executable linking, #279](https://github.com/medz/dartc/issues/279)

## Native time per call

M3 Max, macOS 27.2.1. The same C host object times 16,777,216 direct calls per sample after warmup, using one dependent chain or eight independent chains. The timed loop excludes input generation, printing and process startup. Sixteen alternating pairs compare `d3870bc6` with the library pass. A separate A/A pair per round estimates noise. Checksums matched on every run.

| Entry and inputs | Before | After | Paired median | Middle 50% | Median absolute A/A |
| --- | ---: | ---: | ---: | ---: | ---: |
| `step`, chain | 0.527 ns | 0.528 ns | −0.1% | −0.3% to +2.5% | 0.9% |
| `step`, eight chains | 0.525 ns | 0.526 ns | 0.0% | −0.4% to +0.2% | 0.9% |
| `callStep`, chain | 1.350 ns | 0.534 ns | −60.7% | −60.9% to −60.1% | 1.6% |
| `callStep`, eight chains | 1.363 ns | 0.539 ns | −60.2% | −60.7% to −59.6% | 0.6% |

A three-way run compared the previous compiler, the new compiler and the independent hand assembly using one host object. All six run orders were repeated four times. Median dependent calls took 1.401, 0.578 and 0.577 ns respectively. Eight-chain calls took 1.405, 0.584 and 0.581 ns. The timing executables for the new compiler and the hand assembly were byte-identical. A separate 16-pair comparison of those two measured 0.585 and 0.584 ns on the dependent chain, with 5.2% median absolute A/A variation.

The historical 0.526 ns was one native timing of the handwritten inline control. A 416 B tail-branch control used 20 B of text and measured 0.773 ns in that session. The 424 B version spends eight more bytes to remove the branch at the call site. [Instruction probes and initial size evidence, #285](https://github.com/medz/dartc/issues/285)

## Compiler cost

The self-build grew by 16,416 B, from 15,399,686 to 15,416,102 B. Single runs of `tool/build.dart` reported 52.8 s and 56.6 s, with peak RSS of 2.46 and 2.58 GiB. Eight alternating pairs using the resulting compilers to build `integer_steps.o` had median wall times of 339.0 and 337.6 ms and peak RSS of 143.89 and 143.69 MiB. These figures measure the compiler process.

## Reproduce

Keep the baseline compiler built before the change. From the repository root, build the candidate compiler with the same SDK and settings. Substitute the two compiler paths below. Both output directories must have an `integer_steps.h` alongside the object.

```sh
out=$(mktemp -d)
mkdir -p "$out/before" "$out/after"
for version in before after; do
  "/path/to/$version/dartc" test/driver/integer_steps.dart \
    --experimental-ssa --target=macos-arm64 --kind=object \
    --header="$out/$version/integer_steps.h" -o "$out/$version/integer_steps.o"
done
dart run bench/native/integer_steps.dart "$out/before/integer_steps.o" "$out/after/integer_steps.o"
clang -Oz -I"$out/before" -c test/driver/integer_steps.c -o "$out/host.o"
for version in before after; do
  object="$out/$version/integer_steps.o"
  app="$out/$version/caller"
  clang "$out/host.o" "$object" -Wl,-dead_strip -o "$app"
  strip "$app" && codesign --force --sign - "$app"
  wc -c "$object" "$app"
  size -m "$object" "$app"
  otool -tv "$object"
  "$app" 9223372036854775807 1 -9223372036854775808 -1
done
dart test test/driver/integer_calls_test.dart
```

To reproduce the hand comparison, place the three A64 instruction words above in the same Mach-O writer and compare the whole object. Run from the root with the same output directory.

<details><summary>Rebuild the 424-byte control</summary>

```sh
cat > "$out/control.dart" <<'DART'
import 'dart:io';
import 'dart:typed_data';
import 'package:dartc_object/dartc_object.dart';

void main(List<String> args) {
  final code = ByteData(12);
  for (final (i, word) in [0xab010000, 0x9a804020, 0xd65f03c0].indexed) {
    code.setUint32(4 * i, word, Endian.little);
  }
  final body = code.buffer.asUint8List();
  final fragments = [
    Fragment('identity', Uint8List.sublistView(body, 8), []),
    for (final name in ['step', 'callStep']) Fragment(name, body, []),
  ];
  File(args.single).writeAsBytesSync(writeMachoObject(
    fragments, {for (final f in fragments) f.symbol: f.symbol},
  ));
}
DART
dart --packages=.dart_tool/package_config.json "$out/control.dart" "$out/control.o"
cmp "$out/after/integer_steps.o" "$out/control.o"
dart run bench/native/integer_steps.dart "$out/after/integer_steps.o" "$out/control.o"
```

</details>

The native driver tests cover signed wraparound, a comparison across a call, and reordered arguments. The forwarding fixture uses a selector that returns its second argument and passes a recursive call as the unused first argument. Both modes must emit that call target and run correctly. [Forwarding fixture](../../../../test/driver/integer_forwarding.dart) · [Driver contracts](../../../../test/driver/integer_calls_test.dart)
