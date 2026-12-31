### 🐛 Fixes

- **A program that allocates nothing can take the `hashCode` of a constant object, such as a value of an enum.** The build failed with `No symbol dartc:runtime.hashAddress`.
