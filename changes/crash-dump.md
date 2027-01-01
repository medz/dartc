### 🐛 Fixes

- **A program that crashes on Linux ends at once.** Where the system saves what crashed, as Ubuntu does, it took about a minute to read the 13 GB that the heap reserves. Now it reads only what the heap has used.
