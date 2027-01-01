### 🐛 Fixes

- **A generic extension type reads the objects that it wraps correctly.** A member of one over a generic class could take an object with narrower type arguments, such as a `List<int>` in a `Table<Object>`, for one that holds its values in another way. It gave wrong values or crashed the program.
