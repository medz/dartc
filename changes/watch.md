### ✨ New

- **`dartc run --watch` runs a program again each time that its source changes.** dartc compiles only what changed. After a change of one line, a program of 57,000 lines runs again in about 0.2 seconds on Linux x64, and fvm and dartdoc in less than a second there and on an Apple M3 Max. Where the source has an error, it tells it and the old program goes on until that is corrected.
