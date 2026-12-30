### 🐛 Fixes

- **A call of a static member that is not supported is refused with its position.** The compiler crashed with `No value has the type nothing.` while it worded the refusal of `C.f()` or `CreationLocation.of(value)` ([#1047](https://github.com/medz/dartc/issues/1047)).
