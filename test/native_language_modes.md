# Linux x64 language execution pilot

Run from the checkout with the pinned Dart SDK, Linux x64 and Python 3. The
pilot needs a native x64 runner, not Docker. It is separate from bare `dart
test` and does not change the required PR checks.

```sh
python3 -B tool/prepare_ci.py
DARTC_NATIVE_TARGET=linuxX64 dart test test/support/native_language_modes.dart \
  --reporter expanded
dart test test/support/native_language_modes_test.dart
```

The pilot uses three existing fixtures: constants, escaping closures that
survive collections, and map/set membership. The normal language test helper
checks each fixture's annotated stdout, stderr and exit code. Each fixture is
translated once, then linked and run unoptimized, optimized, and optimized
with collection on every allocation. The pilot does not emit unused targets.
The regular language suites retain their original target and mode selection.

Only a linked image that runs under the bounded native supervisor and matches
its output can add an entry. The pilot requires exactly nine entries, one for
each fixture and mode on Linux x64; duplicate, missing and wrong-target entries
fail. This proves host language execution, not SSA ownership or C ABI coverage.
