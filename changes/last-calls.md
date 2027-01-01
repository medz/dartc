### 🐛 Fixes

- **With `dartc run` and `dartc test`, a stack trace has the functions whose last call failed.** Such a call was compiled to a jump, so the function that made it was missing. Last calls that can go round, as of two functions that call each other, are still jumps and take no stack ([#1065](https://github.com/medz/dartc/issues/1065)).
