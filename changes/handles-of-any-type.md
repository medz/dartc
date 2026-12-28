### 🐛 Fixes

- **A value of any type can be passed to C as a `Handle` and come back as one.** Since 0.8.0 a native function whose Dart signature said `String` or another type in place of `Object` did not compile, and a callback with such a parameter gave C `null` or crashed. A value of another type than the signature says throws a `TypeError` ([#963](https://github.com/medz/dartc/issues/963)).
