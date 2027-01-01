### ✨ New

- **Programs for Windows can have C libraries inside them too.** `--asset` takes a `.lib` or `.obj` from the compilers of Microsoft, LLVM or GCC, from any system. An import library of `lib.exe` or `llvm-lib` given as one more asset tells where other functions of DLLs are. Such a program needs Windows 10 or later. Stack checks of `/GS` happen when a function returns, but not when an exception or `longjmp` leaves it.
