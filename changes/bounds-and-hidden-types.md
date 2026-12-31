### 🐛 Fixes

- **A function type keeps that a type parameter is bounded by `Object?`.** With `T Function<T extends Object?>() make;`, `make().anything` was allowed, as if `make()` were `dynamic`. That is only so without a bound.
- **A member of a class hides a type or an import prefix of the same name in that class.** After `int get String => 1;`, `String` is no type there.
