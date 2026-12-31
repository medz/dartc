### ✨ New

- **A frame of a stack trace names its source and line.** `#0 dig` is `#0 dig (main.dart:2)` now, also for a function that became part of its caller, though without a column. A program that records traces, as one that uses `async` does, grows: the compiler by about a twelfth and a program of a few lines by about 6 KB ([#1065](https://github.com/medz/dartc/issues/1065)).
- **A stack trace tells who waits.** After an `await` the trace goes on with `<asynchronous suspension>` and each body that waits, as on the Dart VM, but it leaves out callbacks of `then` and `Future.wait` and stops at one of `listen`. This adds about 1 KB to such a small program ([#1065](https://github.com/medz/dartc/issues/1065)).
