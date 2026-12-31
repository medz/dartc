### 🐛 Fixes

- **A program without a heap can set `exitCode`.** `void main() { exitCode = 3; }` ended the build with `No symbol dartc:runtime.countCollections`, since nothing in it allocates ([#1089](https://github.com/medz/dartc/issues/1089)).
