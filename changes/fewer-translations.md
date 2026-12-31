### ⚡ Speed

- **Programs with very many combinations of type arguments compile faster.** dartc translates such a program again with more shared code. It now decides in one step what took two, so `fvm` compiles 10% faster with 8% less memory. The executables are the same, byte for byte.
