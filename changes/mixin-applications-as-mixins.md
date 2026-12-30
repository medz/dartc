### 🐛 Fixes

- **A mixin class can be another name for `Object` with a mixin.** With `mixin class Named = Object with Counts<int>;`, `class A with Named {}` was refused because the members of `Counts` were not implemented. In a library from before Dart 3.0, such a class without `mixin` can be mixed in too.
