### 🐛 Fixes

- **A method of a `StringBuffer`, taken as a function value, builds** when a class implements `StringBuffer` without extending it, as `SourceMapBuffer` in `package:sass` does. The compiler said that the operation is not supported yet, at the `if (_wide case final wide?)` of `StringBuffer.toString` ([#1143](https://github.com/medz/dartc/issues/1143)).
