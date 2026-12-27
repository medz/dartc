### ⚡ Speed

- **Reading a `Float32List` in a loop no longer calls a function where the loop does more than a few things, and its numbers stay singles on their way to another list or into a `Float32x4`.** Making a `Float32x4` of four elements takes a third of the time it did, and `Float32x4.splat` of one a little over half.
