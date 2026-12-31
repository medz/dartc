### 🐛 Fixes

- **A constant constructor may use an operator or `length` of an extension on its parameters.** `const Tester(Object o) : value = -o;` was refused, although only a constant made with it is an error.
- **More mistakes are found.** These built before: an object whose `call` is a field or a getter where a function is wanted, `const` for the variable of a `for`-`in` loop, and one file as a part of two libraries.
