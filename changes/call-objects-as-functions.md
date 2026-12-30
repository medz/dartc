### 🐛 Fixes

- **An object of a generic class with a method `call` can stand for a function.** `final Function run = Runner<int>();` crashed the compiler.
- **A call of a function whose type is a type variable can give all arguments that the variable stands for.** In a class that extends `Base<int Function(int, {int by})>`, a call with `by:` crashed the compiler if the bound of the variable does not name it.
