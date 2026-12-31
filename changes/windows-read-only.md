### 🐛 Fixes

- **`File.delete` and `Directory.delete` take files that are read-only on Windows**, as those that Git keeps. They ended with `Access is denied`.
