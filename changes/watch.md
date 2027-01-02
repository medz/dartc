### ✨ New

- **`dartc run --watch` runs a program again each time that its source changes.** dartc compiles only what changed. On Linux x64, after a change of one line, a program of 57,000 lines runs again in about 0.2 seconds, fvm in 0.3 and dartdoc in 0.5. Other systems link the whole program again, which takes about 2 seconds for fvm and dartdoc on an Apple M3 Max. Where the source has an error, it tells it and the old program goes on until that is corrected.
