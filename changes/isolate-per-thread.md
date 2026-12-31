### ✨ New

- **`--isolate-per-thread` lets the threads of a host run a library at the same time.** Each thread that calls it has an isolate of its own, with its own top-level variables, which ends with the thread. Without the option they share one isolate and take turns, as before ([#1061](https://github.com/medz/dartc/issues/1061)).
- **A worker that a library starts can go on after the call returns.** It can call C, which can call the library again. A shared library that is unloaded stays until its last worker has ended.

### 🐛 Fixes

- A port of a library that keeps no call from returning gets its messages when C calls the library again.
- Unloading a library runs what its objects registered with `NativeFinalizer`.
