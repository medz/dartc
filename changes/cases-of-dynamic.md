### 🐛 Fixes

- **A switch expression on a `dynamic` value can cover it with `null` and `Object`.** This holds for `FutureOr<dynamic>` and for what is in lists and records, too. A type parameter `T` can be covered with `T _?` and `null` again ([#928](https://github.com/medz/dartc/issues/928)).
- **A null check on a type with null no longer counts as a case for null.** A case such as `dynamic v?` was taken for one that matches all values, and null then gave a wrong result instead of an error when compiling ([#928](https://github.com/medz/dartc/issues/928)).
- **`import '/a.dart'` in a package starts at the package's `lib` directory.** It was looked for at the root of the disk ([#928](https://github.com/medz/dartc/issues/928)).
