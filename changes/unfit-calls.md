### ⚡ Speed

- **Programs that call functions through `dynamic` build faster and are smaller.** Each function of the program had its own code for each way that such a call passes arguments, even where it only throws. Now all functions that a call does not fit share that. `fvm`, whose packages make some 160 kinds of such calls, builds in two fifths less time.

### 🐛 Fixes

- **A call through `dynamic` with a wrong number of arguments throws a `NoSuchMethodError`** also if a type argument breaks its bound. That was a `TypeError`.
