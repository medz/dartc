# Integer calls on macOS ARM64

`test/driver/integer_steps.dart` exports three C functions. `identity` returns its argument, `step` returns the wrapped sum unless it is negative, and `callStep` calls `step(identity(x), y)`. The object contract requires all three bodies from `pub/` and refuses legacy code. The mixed `integer_calls` fixture permits the existing runtime and checks the counter, exception path and Int32 adapter from a real C caller.

The language defines `+` and `<` as operator invocations. This native target implements `int` with signed 64-bit wrapping and exports these entries with the Int64 C ABI. After `adds`, N is the sign of the wrapped sum. At `INT64_MAX + 1`, N and V are both set. Testing LT (N differs from V) would return the wrong answer. [Additive and relational expressions](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16516-L16654) · [int declaration](../../../../src/sdk/std/lib/core/int.dart) · [Native probes](../../../../test/driver/integer_sign.dart)

## Retained bytes

These are native Apple ld results on an M3 Max with macOS 27.2.1, Dart 3.14.0 and Apple Clang 21. The baseline was `ac6c6fc0`, which includes #284. Build each correctness caller once with `clang -Oz`, link that same host object with `-Wl,-dead_strip`, then strip and ad-hoc sign both copies under the same basename.

| Artifact | Whole file before → after | `__text` before → after |
| --- | ---: | ---: |
| Pure object, MIR optimization off | 472 → 464 B | 76 → 68 B |
| Pure object, MIR optimized | 464 → 456 B | 68 → 60 B |
| Pure object linked with the three-export C caller | 33,488 → 33,488 B | 256 → 248 B |
| Mixed object, MIR optimized | 116,368 → 116,336 B | 53,508 → 53,480 B |
| Mixed object linked with its C caller | 116,672 → 116,672 B | 53,764 → 53,736 B |

The optimized pure object contains 4 B of `identity`, 12 B of `step` and 44 B of `callStep`. Its other 396 B comprise 312 B of Mach-O header and load commands, 4 B of alignment, 48 B of symbols and 32 B of strings. In the mixed object the four `pub/` bodies shrink from 92 to 64 B. The preceding 53,412 B of legacy instructions and the legacy writer's following 4 B memmove stub compare byte for byte. Both final C programs fit in the same segment layout before and after.

A caller referencing only `step`, and one referencing only `callStep`, each retains all three symbols with Apple ld. This writer resolves calls within a single indivisible section. Separate atoms need linker-visible references for ordinary and tail branches. [Executable linking, #279](https://github.com/medz/dartc/issues/279)

Whole-process peak RSS for the pure C caller was 1.75 MiB in both builds on the eight correctness inputs. The mixed caller went from 1,840 to 1,856 KiB with the default ad-hoc identity. Re-signing copies of those same binaries with the explicit identity `caller` reversed the medians to 1,856 and 1,840 KiB in 32 randomized runs per copy. The one-page difference depends on the host signature. Peak RSS for the Markdown control was 14.27 MiB in both builds.

## Time per call

Compile the C timing loop once per exported entry. Sixteen alternating native A/B pairs and sixteen A/A pairs use 16,777,216 calls per sample after warmup. The same 256 runtime operands feed either one result-dependent chain or eight independent chains. Input generation, output and process startup are outside the clock. Each sample returns a checksum. Each time includes the C loop and direct call.

| Entry and inputs | Baseline | Candidate | Paired median | Middle 50% | Median absolute A/A |
| --- | ---: | ---: | ---: | ---: | ---: |
| `step`, chain | 0.789 ns | 0.553 ns | −29.5% | −30.5% to −28.1% | 1.5% |
| `step`, eight chains | 0.535 ns | 0.535 ns | +0.5% | −1.0% to +2.2% | 1.9% |
| `callStep`, chain | 1.562 ns | 1.306 ns | −16.2% | −17.4% to −15.3% | 2.6% |
| `callStep`, eight chains | 1.597 ns | 1.325 ns | −16.9% | −17.6% to −15.1% | 1.2% |

In `step`, the select can use the addition's flags directly. In `callStep`, the first call still returns locally. The second callee now returns directly to the C caller. With flag selection alone, the dependency-chain `step` improved by 30.1% and both `callStep` timings stayed within A/A variation. An experimental stack writeback saved eight more bytes of text in the original wrapper with no resolved speed gain. Handwritten controls that also remove the identity call fit in 416 B with a tail branch (20 B of text) or 424 B with an inline body (28 B of text), using the same object writer. A separate 16-round native comparison measured the compiled wrapper, hand tail branch and hand inline body at 1.349, 0.773 and 0.526 ns per dependent call respectively (1.356, 0.772 and 0.554 ns across eight chains). These controls quantify the opportunity for eliminating the first call. [Library MIR optimization, #280](https://github.com/medz/dartc/issues/280) · [Cross-linked #284 measurements and instruction probes](https://github.com/medz/dartc/issues/285)

The Markdown changelog benchmark exercised the existing executable path. Before and after, the standalone program was byte-identical at 1,166,186 B, and rendered the same 59,532 output bytes as the SDK on the 49,163 B input. Twelve alternating CLI runs had medians of 43.40 ms before, 43.39 ms after and 26.56 ms for the SDK. This application measures the legacy path while the new backend serves these native objects.

The compiler built itself to 15,399,686 B both times. The build step reported 57.7 s before and 49.5 s after on single runs, with maximum RSS of 2.54 and 2.49 GiB respectively. Use the repeated native runs above for generated-code timing.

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

The driver test checks register and immediate additions, both wrap boundaries, nonzero and reversed comparisons, a comparison after a call, and a tail call that swaps argument registers. It runs the native caller with optional MIR optimization enabled and disabled.
