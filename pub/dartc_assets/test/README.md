# Asset package tests

With the pinned Dart SDK and the workspace resolved, run from the repository root:

```sh
dart test pub/dartc_assets/test
```

These tests check how `--asset` options are read, which supplies are placed
for the IDs a program references, and the headers of the
[ELF](https://refspecs.linuxfoundation.org/elf/gabi4+/ch4.eheader.html) and
[Mach-O](https://github.com/apple-oss-distributions/xnu/blob/main/EXTERNAL_HEADERS/mach-o/loader.h)
libraries placed. `test/command_test.dart` runs programs that load them.
