### 🐛 Fixes

- **A program whose main isolate is ended by `kill` or `Isolate.exit` fails.** It ended with `exitCode`, so 0 unless the program set it, as if all had gone well. It now writes what ended it to standard error and ends with 255 ([#1066](https://github.com/medz/dartc/issues/1066)).
