### ✨ New

- **The compiler is a library for C too.** Each release has `libdartc-<system>_<processor>.tar.xz` with an object, a static and a shared library, `dartc.h` and an example. Its one function, `dartc_run`, takes the arguments of `dartc build` or `dartc check`, and several threads can call it at once.

### 🐛 Fixes

- **Two builds of one output at the same time no longer take each other's unfinished file.** This also holds for the configuration of packages and the records of build hooks.
