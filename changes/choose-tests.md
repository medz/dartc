### ✨ New

- **`dartc test` chooses tests by name, tag and preset** with `-n`, `-N`, `-t`, `-x` and `-P`, and reads `dart_test.yaml`. Both mean what they do for `package:test`. `@Tags` at the top of a file counts too ([#1167](https://github.com/medz/dartc/issues/1167)).

### 🐛 Fixes

- **`@Timeout` at the top of a test file works if its `main` is asynchronous** ([#1167](https://github.com/medz/dartc/issues/1167)).
