### ✨ New

- **A program from `dartc build` with `async` functions or `catch (error, trace)` prints the stack trace of an error that nothing catches.** It grows by some 100 to 250 bytes, and a failed cast or null check may still print only its text. Any other program does not change by a byte. [#964](https://github.com/medz/dartc/pull/964)
