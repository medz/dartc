### ✨ New

- **`dartc:memory` reads and writes memory outside of the heap.** An `Address` has memory of its own with `Address.allocate`, numbers of each width at any place, and words that several isolates can use at the same time. Nothing is checked, as for a pointer of C. A program that does not import it stays as it was. `package:dartc/memory.dart` is the same library for code that other compilers read too, which have all but the shared words. This is an experiment: a later version may change it.
