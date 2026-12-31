### 🐛 Fixes

- A library with an isolate for each thread (`--isolate-per-thread`) can call `Isolate.exit` also if it starts no isolates. The build failed with `No symbol dartc:runtime.endIsolate`.
