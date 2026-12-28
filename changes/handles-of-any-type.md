### 🐛 Fixes

- **A value of any type can be passed to C as a `Handle` and come back as one.** Since 0.8.0 the Dart signature had to say `Object` or `Object?`, and a call with `String` or another type in its place did not compile. Callbacks whose parameters have such types get their arguments again. They got none, and C got `null` for the result or the program crashed. A `Handle` for an object of another type than the signature says throws a `TypeError` ([#963](https://github.com/medz/dartc/issues/963)).
