### ⚠️ Breaking changes

- **`package:dartc/ffi.dart` replaces `package:dartc/interop.dart`.** Change the import: `@Export` works as before. A library that still uses the old one ends with `library exports no functions`.

### ✨ New

- **`dartc:ffi` has `@Export` without a package.** `package:dartc/ffi.dart` is the same library for code that other compilers read too. All libraries that dartc adds to those of the language begin with `dartc:`. `if (dartc.library.ffi)` tells in an import whether there is one.
