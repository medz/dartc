# Build hook package tests

With the pinned Dart SDK and the workspace resolved, run from the repository root:

```sh
dart test pub/dartc_hooks/test
```

These tests write small workspaces as pub resolves them and run their
packages' build hooks: in dependency order, with metadata passed on, kept
while their compiler, sources, inputs and dependencies stay the same, once for
each target, and with `--asset` supplies winning. The official `dart` compiles the hooks here so that
the runner is tested apart from what dartc can compile;
`test/hooks_test.dart` has dartc compile a `native_toolchain_c` hook and one that
picks a library for the target.
