### ✨ New

- **`Thread` of `dartc:thread` runs a function in a thread of its own, on memory that it shares.** It has no isolate and no heap, so it starts as fast as one of C, and a small program gets about 400 bytes larger. The compiler refuses a function that needs objects or variables. An error in a thread says where it happened and ends the process. This is an experiment, and works only with dartc.
