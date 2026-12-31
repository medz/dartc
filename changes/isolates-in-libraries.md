### ✨ New

- **Libraries can start isolates with `Isolate.run` and `Isolate.spawn`.** Each worker isolate has its own heap and top-level variables, and the outermost export runs the event loop. C can read a result buffer as soon as the call returns if the call waits for the result, as `Isolate.run` lets it ([#1019](https://github.com/medz/dartc/issues/1019)).
