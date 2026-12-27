### 🐛 Fixes

- **`dartc run` and `dartc test` print the stack trace of an error that nothing catches.** It is the one that `catch (error, trace)` gets, also for an error of a future or a timer. The main isolate printed only the text of the error. Programs from `dartc build` do not change by a byte.
