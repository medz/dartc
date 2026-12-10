# Object package tests

With the pinned Dart SDK and the workspace resolved, run from the repository root:

```sh
dart test pub/dartc_object/test
```

From `pub/dartc_object/`, run `dart test` to select the same suite.

These tests inspect the [BSD archive header](https://github.com/openbsd/src/blob/master/include/ar.h)
and [Mach-O archive symbol index](https://github.com/apple-oss-distributions/cctools/blob/main/include/mach-o/ranlib.h)
without native tools. They do not replace the native C linking and execution tests.
