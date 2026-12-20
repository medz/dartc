# Asset package tests

With the pinned Dart SDK and the workspace resolved, run from the repository root:

```sh
dart test pub/dartc_assets/test
```

These tests check how `--asset` options are read, which supplies are placed
for the IDs a program references, and the headers of the
[ELF](https://gabi.xinuos.com/elf/02-eheader.html) and
[Mach-O](https://github.com/apple-oss-distributions/xnu/blob/main/EXTERNAL_HEADERS/mach-o/loader.h)
libraries placed. Linux accepts the generic and GNU
[`EI_OSABI` values](https://github.com/bminor/glibc/blob/master/elf/elf.h#L121-L137).
For Mach-O, the ARM64 slice may declare several platforms, including macOS.
The loader remains responsible for the signature and external dependencies.

Run `dart test test/command_test.dart --tags native` to exercise the calls.
The bundled `abs` export counts invocations, so the caller can distinguish
it from the process symbol and see whether two live handles share state.
