### ⚡ Speed

- **Reading a top-level or static variable that holds a new object costs one load.** Where making the object only allocates and computes, it happens before `main`, and no read asks whether it has happened. Small functions also move into the `try` blocks that call them. `package:alien_signals` runs its ten workloads in 5% to 44% less time on x64 ([#922](https://github.com/medz/dartc/issues/922)).
