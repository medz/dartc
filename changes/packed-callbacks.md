### 🐛 Fixes

- **A callback reads the fields of a packed struct that C passes by value.** An `Int32` field that did not start at a multiple of four bytes had a wrong value, without an error, and so could an `Int16` field.
