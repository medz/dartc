### ✨ New

- **Libraries can start isolates with `Isolate.run` and `Isolate.spawn`.** Each worker isolate has its own heap and top-level variables, and the outermost export runs the event loop until the work finishes, so C can read result buffers as soon as the call returns ([#1019](https://github.com/medz/dartc/issues/1019)).
