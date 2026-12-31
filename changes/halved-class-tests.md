### ⚡ Speed

- **Programs with many classes compare and look up values faster.** `==` and `hashCode` of a value of any type find its class in fewer steps, and `List.indexOf` no longer calls `==` for objects that have the equality of `Object`. Benchmarks with `xml` execute 26% fewer instructions, those with `sass` and `petitparser` 4% fewer.
