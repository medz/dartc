### 🐛 Fixes

- **A class that only shares the name of a method no longer stops the build.** A call such as `pattern.allMatches(text, 0)` failed with "an operation on values of several types" if any class had an `allMatches` that could not take it, and a generic one crashed the compiler. ([#1124](https://github.com/medz/dartc/issues/1124))
