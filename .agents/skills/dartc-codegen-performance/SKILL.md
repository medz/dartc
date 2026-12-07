---
name: dartc-codegen-performance
description: Use at the start of dartc work that affects generated instructions, runtime services, linking or artifact size. Measure retained bytes and native execution on the program that exercises the change.
---

Start with a Dart program, the observable result and the rule in the pinned language specification or the applicable library or C ABI contract. Identify the least work that contract permits. For a small kernel, a scalar or handwritten control with the same ABI shows how much work might be eliminated. Label the control until dartc emits it. Build the Dart program with optimization on and off. Keep inputs that would make a plausible faster implementation return the wrong value, lose an effect or change an exported entry.

Establish who builds and runs the code before changing it. For an SSA object, name the required bodies in `SsaObjectContract` and disable legacy code when the program permits it. For a mixed artifact, follow the actual calls through new functions, adapters and retained runtime services. For a final binary also identify the startup code, host libraries and linker. Repeat with the same input, target, toolchain, flags and caller. SDK or C output can supply an independent comparison.

- **Size.** Record the whole object and final linked file. Identify the changed functions, text, data, metadata and alignment. For a reachability change, link callers that need different exports and check which symbols survive. Keep exact object bytes for a fixture owned entirely by `pub/`.
- **Runtime.** Time the affected code on the target CPU. Check outputs outside the timed interval. Profile the representative program to locate the hot path, then inspect its machine code for dependent instructions, spills, branches and calls. Alternate baseline and candidate and measure baseline against itself. Report the workload, median, variation and opposing cases. Measure peak RSS separately when allocation or retained storage changes. Mark model or emulator results as such.
- **Compiler cost.** Record `tool/build.dart` build time and output bytes separately. For a speed or size claim say what improved, what stayed within measurement noise and what remains in the legacy or host path. Keep application claims tied to a measured application.

For a worked macOS ARM64 example with a pure object, a mixed control and a repeatable native caller, read [integer_steps](references/integer_steps.md).
