### ⚡ Speed

- **A program that C calls back keeps its values in registers.** Before, one callback anywhere made every function of the program keep its objects in memory around calls. On macOS that was every program that looks up a host name. Now only the function whose call leads to the callback does so.
