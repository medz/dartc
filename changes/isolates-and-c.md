### 🐛 Fixes

- **A Linux program without a C library can read `NativeApi.initializeApiDLData`.** It crashed, because nothing gave its threads the word that tells C which isolate they are in ([#1015](https://github.com/medz/dartc/issues/1015)).
- **Isolates of a Linux program can call C through `@Native`.** The C library did not know their threads if the program opened no library itself, so calls such as `malloc` could corrupt memory.
