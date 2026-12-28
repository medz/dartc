### ⚡ Speed

- **`Float32x4`, `Int32x4` and `Float64x2` in fields and variables take no memory of their own.** An object, a closure or a static variable now holds the 16 bytes itself, so writing one no longer allocates. Updating such a field takes 36% of the time it did, and is faster than with the official compiler.

### 🐛 Fixes

- Two reads of one element of a `Float32x4List`, or of the lists of the other two types, are equal and `identical`. Values of these types now compare by their bits, also as keys of maps and in sets. So one with a NaN equals itself, and `0.0` and `-0.0` make different values, unlike with `==` of a `double`. Two with the same bits are one key of an `Expando`, which keeps what it has for one as it does for a constant. A `WeakReference` to one is never cleared, and a `Finalizer` for one is never called.
