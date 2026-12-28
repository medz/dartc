### 🐛 Fixes

- **A program from `dartc build` prints the stack trace of an error that nothing catches, if it records traces anyway.** One with `async` functions or `catch (error, trace)` does. It grows by some 100 to 250 bytes. Any other program prints only the text of the error, and does not change by a byte.
