### 🐛 Fixes

- **A comparison of `text[i]` within a `try` no longer stops the compiler** with a `TypeError` in `numberValues`, which it did in 0.9.2 and 0.9.3 if the program also throws an object whose text reads a unit of another text (#980).
