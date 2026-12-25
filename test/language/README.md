# Expected results of the language tests

[Language tests](../language_test.dart) and [C callers](../library_test.dart)
take what they expect from the rules below.

## What a caller observes

The [language scope](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L488-L509) leaves most library behavior to the public
interfaces. The rules below use the pinned specification plus the adopted
Dart 2.12, 2.13, 2.15 and 3.0 features that dartc's language version has.
Examples and rationale supply no extra requirements. On these native hosts [print](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/print.dart#L7-L18)
writes the converted value followed by LF. [Booleans](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/bool.dart#L209-L210)
print `true` or `false` and [integers](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/num.dart#L500-L511)
use decimal notation.

### Integers and the C boundary

[steps.dart](../library/steps.dart) binds the [arguments](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12705-L12728)
and [local](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18249-L18264), then [selects](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16293-L16303) `y`
when the sum is negative. [Addition](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/num.dart#L105-L110)
on these [native integers](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/int.dart#L7-L10)
wraps to signed 64 bits **before** the [comparison](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/num.dart#L212-L217).
The ordinary call must return the same result even when inlined.

| x | y | direct_sum and record_sum | step and call_step |
| ---: | ---: | ---: | ---: |
| 3 | 4 | 7 | 7 |
| −6 | 2 | −4 | 2 |
| −2 | 2 | 0 | 0 |
| INT64_MAX | 1 | INT64_MIN | 1 |
| INT64_MIN | −1 | INT64_MAX | INT64_MAX |

[Export](../../pub/dartc/lib/src/interop/annotation.dart) and
[Int64](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/native_type.dart#L61-L65) give all four entries
the same C ABI, `int64_t (int64_t, int64_t)`. The [host](../library/caller.c)
uses the generated header, calls each entry from an object, static archive
and loaded shared library, and checks the table without signed C overflow.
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
  requiring an Error or Exception. A missing or substituted
  marker gives −1, an eager conversion gives −2. Only the explicit call to
  the user's method produces the [interpolated text](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9759-L9776) and
  increments the counter.

### Public collection contracts

[collections.dart](collections.dart) calls `duplicates`, which passes the
[low bit](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/int.dart#L86-L98) of 3 to `distinct`.
That function uses the same `hash` as a callback. Keys 1 and 3 collide.
Of the four inputs `3,1,2,1`, one is a duplicate.
[Set](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/set.dart#L155-L205) contains 1, 2 and 3 once
each and excludes 4. Two [joins](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/iterable.dart#L451-L464)
of the same unchanged [HashSet](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/collection/hash_set.dart#L7-L34)
must give the same permutation. All six are valid. No order is compared
across executions, mutations or hosts.

[LinkedHashSet](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/collection/linked_hash_set.dart#L11-L25)
and [LinkedHashMap](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/collection/linked_hash_map.dart#L7-L24)
retain `3,1,2` after adding 1 again or changing its value, with values
`30,11,20`. Removing 3 and reinserting it gives `1,2,3` and `11,20,31`.
Reordering named fields preserves [record equality](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L717-L727).
Equal records must have [equal hashes](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/record.dart#L97-L107).
No particular hash, width or evaluation order is required.

### Uncaught errors

[uncaught.dart](uncaught.dart) uses the same throw without a handler.
The [language](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L1344-L1346) suspends the isolate. Exit 1, empty
stdout and the marker text on stderr are dartc process behavior. The
[parallel output case](../parallel_test.dart) reports the first failure,
[StateError](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/iterable.dart#L688-L692) from
`single` with no arguments or [FormatException](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/int.dart#L443-L461)
from parsing `x`. Punctuation, trace frames and diagnostic prose are free.
