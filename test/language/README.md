# First language expectations

These are the caller inputs for [#233](https://github.com/medz/dartc/issues/233)
and [#246](https://github.com/medz/dartc/issues/246). Run from the repository
root on macOS ARM64, Linux ARM64 and Linux x64.

```sh
git submodule update --init third_party/language third_party/co19
dart pub get
dart run patchwork apply analyzer
dart test --tags native -r expanded
dart test test/code_rules_test.dart test/programs_test.dart -r expanded
```

[Language tests](../language_test.dart) and [C callers](../library_test.dart)
require native execution. The command uses the host by default. Run both
`--report-backend` and `--only-ssa --report-backend`, first normally and
then with `--no-simplify-mir`. The API controls explicitly select the host
and compare all optimizations with the empty set. Report refusals, skips
and remaining body owners separately. A pure test change claims no speedup.

## What a caller observes

The [language scope](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L488-L509) leaves most library behavior to the public
interfaces. The rules below use the pinned specification plus the adopted
Dart 2.12, 2.13, 2.15 and 3.0 features applicable to Dart 3.14. Examples and
rationale supply no extra requirements. On these native hosts [print](../../src/sdk/std/lib/core/print.dart#L7-L18)
writes the converted value followed by LF. [Booleans](../../src/sdk/std/lib/core/bool.dart#L209-L210)
print `true` or `false` and [integers](../../src/sdk/std/lib/core/num.dart#L500-L511)
use decimal notation.

### Integers and the C boundary

[steps.dart](../library/steps.dart) binds the [arguments](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12705-L12728)
and [local](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18249-L18264), then [selects](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16293-L16303) `y`
when the sum is negative. [Addition](../../src/sdk/std/lib/core/num.dart#L105-L110)
on these [native integers](../../src/sdk/std/lib/core/int.dart#L7-L10)
wraps to signed 64 bits **before** the [comparison](../../src/sdk/std/lib/core/num.dart#L212-L217).
The ordinary call must return the same result even when inlined.

| x | y | direct_sum and record_sum | step and call_step |
| ---: | ---: | ---: | ---: |
| 3 | 4 | 7 | 7 |
| −6 | 2 | −4 | 2 |
| −2 | 2 | 0 | 0 |
| INT64_MAX | 1 | INT64_MIN | 1 |
| INT64_MIN | −1 | INT64_MAX | INT64_MAX |

[Export](../../pub/dartc/lib/src/interop/annotation.dart) and
[Int64](../../src/sdk/std/lib/ffi/native_type.dart#L61-L65) give all four entries
the same C ABI, `int64_t (int64_t, int64_t)`. The [host](../library/caller.c)
uses the generated header, calls each entry from an object, static archive
and loaded shared library, and checks the table without signed C overflow.
The named SSA bodies are `step`, `callStep`, `directSum` and `recordSum`.
The existing narrowing and list calls retain their separate checks.
For a longer executable input use [sum](../../bench/programs/sum.dart) and
[record_sum](../../bench/programs/record_sum.dart) with seed `37`.
[The independent recurrence](../../bench/answers.dart) gives `1504830629`.

### Evaluation, exceptions and identity

- [records.dart](records.dart) projects the first field of a pair.
  Dart 3.0 [evaluation and getters](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L657-L680) require both calls in
  source order, hence the trace `12`. With no arguments the projection is
  `7`. With one argument the second call throws `1`, which
  [stops the expression](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8559-L8564) and reaches the integer handler.
  Dropping that call would produce `8` and trace `1`.
- Only the [cast](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L17883-L17891) is inside the second handler's try block.
  Under [sound null checking](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L2104-L2108), `0 as int` yields `0`
  and casting the string `bad` to `int` throws an object implementing
  [TypeError](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L1328-L1333). Only that handler returns `-1`.
- The record passed as `Object` [has](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L804-L805) an integer positional field
  and an integer named `x`. The [type tests](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L2067-L2070) return true for
  that [shape](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L382-L389) and false with `y` [instead](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L424-L429).
  [Object Identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8567-L8598) together with [record identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L773-L782)
  rules out a non-record, a different shape and a different corresponding
  integer. The last check may print **either** boolean, independently in
  each run. The order in which named fields were written is immaterial.
- [marker.dart](marker.dart) with argument `x` prints `1`, `marker(1)`, `1`.
  The [throw operand](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L610-L611) may be any suitable non-null object.
  [Throw](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L11764-L11777) and [matching](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19272-L19286) preserve the
  very same object. The [untyped catch](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19195-L19200) accepts it without
  requiring an Error or Exception. SSA `delivered` calls the existing
  compiler's `recover`, which calls SSA `fail`. A missing or substituted
  marker gives −1, an eager conversion gives −2. Only the explicit call to
  the user's method produces the [interpolated text](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9759-L9776) and
  increments the counter.

### Public collection contracts

[collections.dart](collections.dart) calls SSA `duplicates`, which passes the
[low bit](../../src/sdk/std/lib/core/int.dart#L86-L98) of 3 to `distinct`.
That function uses the same SSA `hash` as a callback. Keys 1 and 3 collide.
Of the four inputs `3,1,2,1`, one is a duplicate.
[Set](../../src/sdk/std/lib/core/set.dart#L155-L205) contains 1, 2 and 3 once
each and excludes 4. Two [joins](../../src/sdk/std/lib/core/iterable.dart#L451-L464)
of the same unchanged [HashSet](../../src/sdk/std/lib/collection/hash_set.dart#L7-L34)
must give the same permutation. All six are valid. No order is compared
across executions, mutations or hosts.

[LinkedHashSet](../../src/sdk/std/lib/collection/linked_hash_set.dart#L11-L25)
and [LinkedHashMap](../../src/sdk/std/lib/collection/linked_hash_map.dart#L7-L24)
retain `3,1,2` after adding 1 again or changing its value, with values
`30,11,20`. Removing 3 and reinserting it gives `1,2,3` and `11,20,31`.
Reordering named fields preserves [record equality](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L717-L727).
Equal records must have [equal hashes](../../src/sdk/std/lib/core/record.dart#L97-L107).
No particular hash, width or evaluation order is required.

## CLI and remaining boundaries

- [uncaught.dart](uncaught.dart) uses the same throw without a handler.
  The [language](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L1344-L1346) suspends the isolate. Exit 1, empty
  stdout and the marker text on stderr are dartc process behavior. The
  [parallel output case](../parallel_test.dart) reports the first failure,
  [StateError](../../src/sdk/std/lib/core/iterable.dart#L688-L692) from
  `single` with no arguments or [FormatException](../../src/sdk/std/lib/core/int.dart#L443-L461)
  from parsing `x`. Punctuation, trace frames and diagnostic prose are free.
  For [compilation](../../README.md#command-reference) check the target,
  backend, failure position and absence of output on refusal.
- [Record text](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L682-L703) in debug builds uses parentheses, comma-space
  separators and `name: value` for named fields. Positional order is fixed.
  Named order and interleaving are free. Release or optimized text is
  unspecified. Neither disabling MIR simplification nor enabling assertions
  identifies a debug build. Leave that mode mapping open for #257.
- The [exploratory programs](../programs) keep explicit decisions. #58
  compares [exact numeric values](../../src/sdk/std/lib/core/num.dart#L18-L34)
  and [order](../../src/sdk/std/lib/core/num.dart#L212-L238) around 2^53 and
  ±2^63. Equal integers and doubles have [equal hashes](../../src/sdk/std/lib/core/num.dart#L46-L53).
  For 2^53 as a double and 2^53 + 1 as an integer,
  [compareTo](../../src/sdk/std/lib/core/num.dart#L55-L79) may return any
  negative integer. Test its sign. #63 tests both [setter checks](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15922-L15934)
  before a store and a [second late final write](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L1592-L1598) by
  observing the original value after failure.
- #60 compares [function types](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L23543-L23559) and their
  [Type objects](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L1250-L1263) after [explicit instantiation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.15/constructor-tearoffs/feature-specification.md#L355-L364).
  Names, types, requiredness and bounds matter. Declaration order and
  bound variable spelling are free. [Type](../../src/sdk/std/lib/core/type.dart#L21-L49)
  promises compatible hashes and leaves spelling open. #33 separately
  specifies dartc's display of `ba`. Shorting through type arguments is
  a dartc decision under #57. Its non-null control checks the instantiated
  type. Leave the nullable path out of language conformance.
- For #61, [omitted arguments](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13341-L13345)
  take the invoked function's default, so both calls use 1. For #64,
  the [alias](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.13/nonfunction-type-aliases/feature-specification.md#L73-L76)
  names `int?`, and [Null](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L471-L477)
  satisfies that bound in either spelling.
- Keep a dynamic operand that evaluates to null separate from the
  non-null marker. [Throw](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L11773-L11777)
  names `NullThrownError`. Dart 2.12 requires
  [assignability to Object](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L610-L611)
  and [allows dynamic](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L923-L928).
  The pinned [co19 case](https://github.com/dart-lang/co19/blob/cc7dba79dcc0d4fd08b18def0bbb43c7de7f6003/Language/Expressions/Throw/evaluation_t04.dart#L18-L24)
  expects `TypeError`. Resolve where the dynamic check happens under
  #235 and #257 before adding a separate expectation.
- Track general catch binding and traces under #235, error fields and
  rendering under #257, generic runtime type tests under #249 and calls
  through tear-offs under #250. #236 owns numeric keys and the
  [NaN bit patterns](../../src/sdk/std/lib/core/double.dart#L25-L41)
  in [words.dart](../values/words.dart), #251 literals, #253 lookup,
  mutation and traversal, #254 UTF-16 and #269 native argument passing.
  A named hash callback or throw body proves only that crossing. Neither
  verifies a complete SSA collection or handler implementation.
