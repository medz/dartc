### ✨ New

- **A program for Linux no longer needs the C library just for `malloc`, `calloc` and `free`**, which the allocators of `package:ffi` call. dartc brings its own, so such a program runs without any file of the system.
- **`dartc build` tells what makes a program for Linux need the C library**, if the source names no library for it. With `--no-libc` that is an error, and so is all else that needs it. In the Dart API it is `CompileOptions(libc: false)`.
