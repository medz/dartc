### ⚡ Speed

- **A struct, union or array of `dart:ffi` takes no memory of the heap where a part of it is read or written at once.** `pointer.ref.field = 1`, and a local variable that only leads to fields, make no object. A loop that updates a thousand structs in memory of C runs 4.2 times as fast.

### 🐛 Fixes

- The memory of a struct that implements `Finalizable` was freed before its variable went out of scope if the program only used its fields.
