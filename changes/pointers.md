### ⚡ Speed

- **A `Pointer` of `dart:ffi` takes no memory of the heap.** In a variable, an argument, a field or a list it is its address, unless something takes any object. A loop that builds a linked list in memory of C runs 2.4 times as fast. Two pointers of one type to one address are identical now, and a `Pointer<Int8>` or other pointer of one known type to the address 0 is `nullptr`, a `Pointer<Never>`. A pointer that was made as a `Pointer<Never>` is of the type of the variable that holds it from then on, and no longer tells that it was one.
