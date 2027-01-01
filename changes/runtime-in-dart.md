### ⚡ Speed

- Programs with growing lists or joined Strings are up to 80 bytes smaller, and dartc spends 0.8% fewer instructions on a program of medium size.
- In a program with threads for its loops, these also copy the parts of a String that joins some of 4 MB and more. That takes less than half the time.
