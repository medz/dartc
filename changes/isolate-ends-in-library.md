### 🐛 Fixes

- **`Isolate.exit` and `Isolate.current.kill` in a library no longer end the process of its host.** They end the Dart code of the library: the call returns to C, and later calls return zero without running ([#1032](https://github.com/medz/dartc/issues/1032)).
- An isolate that opened a file and closed it leaves nothing behind when it ends. It kept 4 KB for the rest of the program ([#1037](https://github.com/medz/dartc/pull/1037)).
