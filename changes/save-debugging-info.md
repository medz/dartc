### ✨ New

- **`dartc build -S <file>` writes the source and line of each call to a file**, also as `--save-debugging-info`. Stack traces of the program then tell where each call is, and `dartc symbolize <file> < trace.txt` puts the files and lines into them. `addr2line`, `llvm-symbolizer` and `gdb` read the file too. What the program does and how fast it is stays the same ([#1065](https://github.com/medz/dartc/issues/1065)).
