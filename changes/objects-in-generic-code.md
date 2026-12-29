### 🐛 Fixes

- **Generic code can make a `Pointer` whose type argument it does not know.** With a function like `Pointer<T> at<S extends NativeType, T extends S>(int address)`, the program ended without an error where its caller used the result. The same went for each class with a type parameter that has a function type or a type of `dart:ffi` as its bound, as in `Call<T Function()>` where `T` is a type parameter of the function around it.
