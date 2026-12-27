### ⚡ Speed

- **`signMask` of `Float32x4`, `Int32x4` and `Float64x2` takes one instruction on x64 and four or five on ARM64.** A comparison with its mask takes a third of the time it did on x64, half of that with the official compiler.
