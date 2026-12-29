### 🐛 Fixes

- **Programs with very many combinations of type arguments compile.** Numbers, booleans and records of these have code of their own as type arguments, so nested generic closures over such types needed millions of functions, and a generic function that calls itself with a record of its type argument had no end. A function with more than 160 combinations now has one body for all types. Programs below that are the same, byte for byte. A generic class with so many combinations is reported at its position, where the build did not end before.
