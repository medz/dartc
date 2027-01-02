### 🐛 Fixes

- **A thread of C that calls a `NativeCallable.listener` ends the process if there is no memory left.** It threw an error that only an isolate can throw.
