### ✨ New

- **A program can have the C libraries that it uses inside it.** Give `--asset` a static library or an object, `dartc build app.dart --asset package:app/sqlite.dart=libsqlite3.a`, and `@Native` functions call it directly: the result is one file, with only the parts of the library that it needs. Build hooks can supply static libraries too. It works for macOS and Linux, and dartc links them itself, without a C toolchain. Not supported yet are functions that run by themselves at the start, thread-local variables and `atexit`.
