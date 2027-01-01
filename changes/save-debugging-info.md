### ✨ New

- **`dartc build -S <file>` writes the source and line of each call to a file**, also as `--save-debugging-info`. Stack traces of the program then tell where each call is, which `addr2line`, `llvm-symbolizer` and `gdb` find in the file. What the program does and how fast it is stays the same ([#1065](https://github.com/medz/dartc/issues/1065)).
