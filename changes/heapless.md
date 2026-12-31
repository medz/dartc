### ✨ New

- **`@heapless` of `dartc:memory` has the compiler make sure that a function does without the heap.** Neither it nor what it calls makes an object, uses one, or reads a variable, and an error names the calls that lead to what is wrong. A path that has to throw is not looked at, so a division may still throw. This is an experiment like the rest of the library.

### 🐛 Fixes

- **A thread of C that calls a `NativeCallable.listener` ends the process if there is no memory left.** It threw an error that only an isolate can throw.
