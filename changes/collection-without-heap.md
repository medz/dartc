### 🐛 Fixes

- **A program without a heap can ask for a collection.** `collectNext` of `dart:dartc.collector` ended the build with `No symbol dartc:runtime.externalBytes` if nothing in the program allocates ([#1025](https://github.com/medz/dartc/issues/1025)).
