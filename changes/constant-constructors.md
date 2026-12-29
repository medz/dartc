### 🐛 Fixes

- **Constant constructors of more packages compile.** The initializers can use a generic function with a type parameter of the class, and read a parameter with `super.` whose default value is the one of the constructor above.
- **`bool.fromEnvironment` and the like work without `const`** if their arguments are constants.
