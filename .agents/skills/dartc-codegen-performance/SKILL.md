---
name: dartc-codegen-performance
description: Use by default before implementing or reviewing dartc features that change generated programs, including frontend and standard-library migration, code generation, runtime services and linking. Measure whole programs, find shorter code, prove the rule that makes it, and measure again.
---

The whole program's size and speed are measured, never proved. Proofs apply to one rule at a time. The work goes in this order:

1. **Baseline.** Build the issue's complete program through the normal CLI with `--require-ssa`, and the applications in `bench/`. Record the whole file and text sizes, and the run time on the target CPU. If the program does not compile, record the diagnostic. Derive the least work the behavior permits from the pinned specification, the public library contract or the C ABI.
2. **Hot code.** Profile the representative program. Read the emitted instructions of its hot functions: spills, branches, calls and checks.
3. **Shorter code.** For a hot fragment, find a shorter instruction sequence with the same effect for every input. A handwritten control can suggest one. Its bytes or time count for dartc only when the compiler produces them from source.
4. **General rule.** Turn the sequence into a rewrite or lowering rule, and state its preconditions: overflow, aliasing, exceptions, preserved registers, visible writes and calls. Prove that the rule preserves Dart semantics for every match in `formal/lean`, using `bv_decide` for bit-vector facts. Make the code that applies the rule checkable: `tool/formal.dart` runs it and has Lean check its output with a checker the theorem proves sound.
5. **Implement and test.** Implement the rule in its `pub/` package, with a test of the package's public entry point. Conformance and fuzzing check whole programs.
6. **Measure again.** Repeat step 1 on the same programs. Alternate the candidate and the baseline, and include a baseline-versus-itself control and an input held out from tuning. Report variation, opposing cases and peak RSS. A change within repeat noise is inconclusive.

Speed work may not grow program bytes. A change for speed, size or compiling also shows what `tool/build.dart` tells before and after: the time dartc takes to build itself, and the bytes it makes. Record compiler cost separately from program cost.
