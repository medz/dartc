### 🐛 Fixes

- **`Isolate.exit` and `Isolate.current.kill` in a library no longer end the process of its host.** They end the Dart code of the library: the call returns to C, and later calls return zero without running ([#1032](https://github.com/medz/dartc/issues/1032)).
