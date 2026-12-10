# Formal models

A model here proves something about a design for every input or every
interleaving, which tests cannot. A proof is tied to the code by a check, not
by a comment: Lean proves a checker sound, and `tool/formal.dart` runs the
code and makes Lean check what it produces, so a change to the code that the
proof does not cover fails.

| Model | Proves | Checked against |
| --- | --- | --- |
| [`lean/dartc/aarch64/parallel_moves.lean`](lean/dartc/aarch64/parallel_moves.lean) | Sequencing a parallel assignment realizes it, for every finite plan | What `sequenceMoves` in `pub/dartc_aarch64` writes for 264 plans |

Lean proves algorithms, with bit-vector facts by `bv_decide`. A protocol
between threads gets a TLA+ model when `pub/` implements it, with its
execution traces checked against the model. `tool/setup.dart` pins Lean by
version and SHA-256 and installs it into `.dart_tool/tools`;
`lean/lean-toolchain` names the same Lean for editors.

```sh
dart run tool/formal.dart
```

## AArch64 parallel moves

The allocator supplies distinct destinations in registers or aligned eight-byte stack slots. Registers x16 and x17 are reserved. Every source denotes its original 64-bit value or a literal. The result must realize all assignments simultaneously and preserve every other non-scratch location. This contract applies at function entry, calls, CFG edges and return. [Allocation](../pub/dartc_aarch64/lib/src/allocation.dart) · [Sequencer](../pub/dartc_aarch64/lib/src/moves.dart)

The Lean model discards self-copies, places a move once its destination is no longer a source, or saves an original source into x16 and redirects its remaining reads. When no copy is ready, distinct destinations fill the equally long list of sources, so x16 is free. Every step strictly decreases twice the remaining length plus one when x16 is free. Constants have no location reads and the emitter writes them after copies. The theorems establish progress, termination, original source values at all destinations, and preservation of untouched locations for arbitrary finite plans. [Proof](lean/dartc/aarch64/parallel_moves.lean)

`accepted_trace` proves that a sequence `accepts` admits performs the plan and changes nothing public besides its destinations. `tool/formal.dart` writes every plan over two registers and a slot, and 200 larger plans of registers, doubles, slots and constants from a fixed seed, sequences each with `sequenceMoves`, and has Lean decide `accepts` for each pair in its kernel. The emitter encodes exactly what `sequenceMoves` writes, one instruction per write and the constant sequence for a literal.
