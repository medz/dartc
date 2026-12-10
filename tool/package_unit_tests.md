# Workspace package unit tests

Use the pinned SDK and workspace dependencies, then run from the checkout:

```sh
dart tool/test_package_units.dart
```

The command considers only actual Pub workspace members directly under
`pub/`. It runs registered portable VM suites in one `dart test` invocation.
The test receipt must show at least the declared number of successful cases in
every suite, with no skips. A missing or unlisted test file, a zero-case suite, or
a partial skip fails the command. The count is a floor, not a list of names:
adding cases to an existing suite does not require a registry edit.

When adding a suite, register its test path and minimum case count in
`_portable` in [test_package_units.dart](test_package_units.dart). A portable
suite must work from the workspace root without package-local configuration,
working-directory assumptions, or native assets. For packages that need
their own `dart_test.yaml`, build hooks or native assets, register the
package and reason in `_packageLocal`. The root command lists those suites
separately. Run them with `dart test` from their package directory, not
through this portable batch.

Package-local `dart test` also works for portable suites. For example,
`cd pub/dartc_object && dart test` runs the archive tests on their own.
The root command does not replace the language and native tests in `test/`.

Run the selector and receipt self-tests with `dart test tool/test`.
