### ⚡ Speed

- **Lists of objects are faster in programs that use HTTPS.** Such a program has lists of `Int32x4`, and each read or write of a list of other objects first asked whether it was one of those. Sorting such a list by insertion takes a third less time, and a binary heap in one up to 45%. The programs are up to 1.9% smaller.
