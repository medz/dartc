### 🐛 Fixes

- **Functions made from one generic function are equal exactly if their type arguments are.** `object.method<String>` and `object.method<Object>` were equal, and two `function<T>` that generic code made with the same `T` were not. The same goes for constructors, as in `Box<T>.new`. It only worked where the types were numbers or `bool`.
