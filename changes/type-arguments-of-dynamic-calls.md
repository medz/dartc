### 🐛 Fixes

- **A call through `dynamic` with type arguments builds** also if several classes inherit a method of that name that takes another number of them. The compiler ended with a `RangeError`, as on `jaspr_cli`.
