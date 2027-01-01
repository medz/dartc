### 🐛 Fixes

- **A library for a phone that fills its heap says so.** With `--isolate-per-thread`, whose heaps have 1 GiB each there, it ended with `stack exhausted` instead of `No memory for the heap.`
