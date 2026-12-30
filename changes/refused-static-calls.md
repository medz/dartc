### 🐛 Fixes

- **A call of a static member that dartc does not support is reported at its position.** The compiler ended with `Bad state: No value has the type nothing.` instead of the message ([#1047](https://github.com/medz/dartc/issues/1047)).
