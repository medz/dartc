### 🐛 Fixes

- **A program from `dartc build` prints the stack trace of an error that nothing catches, if it records traces anyway.** One with `async` functions or `catch (error, trace)` does. A check that fails, as of a cast or an index, may still print only its text. The program grows by some 100 to 250 bytes. Any other program prints only the text of the error, and does not change by a byte.
