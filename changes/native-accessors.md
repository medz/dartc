### 🐛 Fixes

- **External getters and setters can be for variables of C.** `@Native<Int>() external int get opterr;` crashed the compiler, and only a declared variable worked ([#1054](https://github.com/medz/dartc/issues/1054)).
