# Hash collection operations

The index read in [#227](https://github.com/medz/dartc/issues/227) depends on the **program being compiled**. At `c0525ff2a2ca81db3ab7bdac07a97b61d14b48c1`, the small test below already gets direct loads. The self-hosted compiler still calls an adapter at the corresponding insertion probes. This is a baseline for [#253](https://github.com/medz/dartc/issues/253), not a compiler change or a speedup.

## Run the workload

With Dart 3.14.0, the pinned dependencies and a macOS ARM64 checkout:

```sh
python3 tool/prepare_ci.py
dart run tool/build.dart
out=$(mktemp -d)
src=bench/collections/hash_operations.dart
build/dartc --target=macos-arm64 --report-backend "$src" -o "$out/hash"
for keys in int text; do
  for collection in map set; do "$out/hash" "$collection" "$keys" 32768 32; done
done
```

Each fresh process builds either an insertion-ordered map or an unordered `HashSet`. Keys and probes are prepared before the stopwatch starts. It times insertion into an empty collection, an equal mix of permuted hits and misses, and full scans. Each scan consumes each key using the same identity comparison, without hashing it. The process checks per-phase totals and each final hit, miss and map value. Columns are phase, elapsed microseconds, operations and checksum. Iteration operations count visited keys, not passes. These costs include the Dart loops, not just table instructions.

Native baseline on Apple M3 Max, macOS 27.2.1, default compiler options. Five runs per case, reversing the case order on alternate rounds. Each run inserted 32,768 keys, made 2,097,152 probes and visited 1,048,576 keys. Median ns/operation (min–max), from [fresh-process timings and peak RSS](operation-times.tsv):

| Collection | Key | Insert | Lookup | Iterate |
| --- | --- | ---: | ---: | ---: |
| LinkedHashMap | int | 16.1 (15.5–35.9) | 6.7 (6.7–13.6) | 8.5 (8.5–13.8) |
| LinkedHashMap | text | 43.0 (40.8–46.1) | 22.5 (21.7–24.8) | 4.5 (4.5–4.7) |
| HashSet | int | 69.9 (69.2–100.1) | 5.0 (4.9–6.1) | 11.0 (10.5–12.7) |
| HashSet | text | 94.2 (92.8–106.7) | 15.2 (15.0–17.6) | 11.1 (10.6–12.1) |

The [companion language test](../../test/programs/library/hash_collection_keys_and_order.dart) checks replacement versus removal/reinsertion, colliding user-defined keys, identity collections, equal text constructed differently, and `1` versus `1.0`. It compares two traversals of the same unmodified `HashSet` rather than assuming an order. The [public map](../../src/sdk/std/lib/collection/linked_hash_map.dart) and [set](../../src/sdk/std/lib/collection/hash_set.dart) contracts do not permit structural mutation during iteration; the test does not require a particular exception for such a mutation.

## Compare the actual probe bodies

```sh
build/dartc --experimental-ssa --report-backend --symbols "$src" -o "$out/hash-symbols"
# Generated standalone entry at the pinned compiler revision above.
entry=.dart_tool/dartc/d4444e3bd5520c5186300ac53ece69f267ec4d4c57561dccc29f9039096ba651/main.dart
build/dartc --symbols "$entry" -o "$out/self-symbols"
for image in "$out/hash-symbols" "$out/self-symbols"; do
  names=$(nm -n "$image" | awk '/\._findValueOrInsertPoint$/ {print $3}' | paste -sd, -)
  xcrun llvm-objdump -d --symbolize-operands --disassemble-symbols="$names" "$image"
done
```

- In the small program, `_LinkedHashMapMixin._findValueOrInsertPoint` has two `add …, lsl #2` / `ldr w1, [x17, #0x18]` index reads, with range-error paths. Neither goes through an adapter.
- In the compiler, **four** `_findValueOrInsertPoint` bodies each have **two** `bl … adapt _Uint32List.[]` sites. The adapter checks the index, reads the 32-bit value and returns a tagged integer; the caller decodes it before testing the pair. The common `_getValueOrData` and `_getKeyOrData` bodies (1769 and 1838 in this image) already use direct loads. This distinguishes locating an insertion/replacement from an ordinary lookup. The small program alone cannot certify a fix in the compiler.
- `--experimental-ssa --report-backend` reports `backend=legacy` for the complete benchmark; `--require-ssa` refuses it. The default and `--experimental-ssa --no-simplify-mir` benchmark executables each measure 164,609 B with identical 105,572 B of `__text`; retaining symbols gives 182,369 B with the same text. These are program sizes, not compiler sizes.

## Recheck self-host attribution

```sh
"$out/self-symbols" "$entry" -o "$out/self" &
pid=$!
sample "$pid" 120 5 -mayDie -file "$out/self.sample"
wait "$pid"
cmp build/dartc "$out/self"
"$out/self" test/programs/program/hello.dart -o "$out/hello" && "$out/hello"
```

In one 5 ms wall-clock `sample` run of that compile, the single main thread yielded 7,800 stacks. Using the explicit [map/set class list](../compiler/self_host/profile_groups.py), 1,342 leaves (17.2%) were in that family. Across instantiations, 331 were in map `_getValueOrData`, 153 in set `_getKeyOrData`, 35 in map `_findValueOrInsertPoint` and 26 in `_isModifiedSince`. Separately, 12 leaves were in `adapt _Uint32List.[]` **across all callers**; these do not measure the saving from eliminating this adapter. [Per-symbol leaf counts and remainder](self-host-leaves.tsv) count a frame's samples minus its immediate children, including leaves below the profiler's five-sample summary cutoff. This run is not a trend against the historical 2,453/30,479: compiler revision and sampling conditions differ.

Separately, `tool/build.dart` reported 56.1 s from source running on the VM and produced a 15,892,182 B compiler. The symbolized compiler had identical 10,113,644 B of `__text`. Its one **profiled** self compile took 44.8 s wall, peaked at 2,533,392,384 B RSS and produced a byte-identical compiler that compiled and ran `hello`. These are single baseline observations, not timing comparisons.

A future optimization needs a backend that owns the probe, a preservation argument for index bounds and value representation, and a matched self-host comparison. This change does not alter either the compiler or the standard library.
