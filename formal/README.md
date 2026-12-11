# Formal models

A model here proves something about a design for every input or every
interleaving, which tests cannot. A proof is tied to the code by a check, not
by a comment: Lean proves a checker sound, and `tool/formal.dart` runs the
code and makes Lean check what it produces, so a change to the code that the
proof does not cover fails.

| Model | Proves | Checked against |
| --- | --- | --- |
| [`lean/dartc/aarch64/parallel_moves.lean`](lean/dartc/aarch64/parallel_moves.lean) | Sequencing a parallel assignment realizes it, for every finite plan | What `sequenceMoves` in `pub/dartc_aarch64` writes for 264 plans |
| [`lean/dartc/aarch64/arithmetic.lean`](lean/dartc/aarch64/arithmetic.lean) | An accepted ADD, SUB or UBFM adds, multiplies or divides by its constant, for every input | What `addConstant`, `shiftLeft` and `shiftRight` in `pub/dartc_aarch64` write for 434 constants |
| [`lean/dartc/optimize/accumulators.lean`](lean/dartc/optimize/accumulators.lean) | A loop that carries the sum returns what a function that adds to its own calls returns | What `accumulateSums` in `pub/dartc_optimize` writes for 268 functions |
| [`lean/dartc/optimize/constructions.lean`](lean/dartc/optimize/constructions.lean) | A loop that links each object into the one before returns what a function that builds objects around its own calls returns, with the same heap and one more object | What `constructInLoops` in `pub/dartc_optimize` writes for 184 functions |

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

## AArch64 constant operands

An addition of a constant becomes one ADD or SUB when 12 bits of its magnitude, shifted by 12 or not, encode it; a subtraction adds the negation. A multiplication by two to the `k` becomes LSL by `k`, and an unsigned division by it LSR by `k`, both aliases of UBFM. The model decodes the 64-bit forms of ADD and SUB (immediate) and UBFM as the Arm architecture defines them, so LSL and LSR follow from UBFM's fields rather than being assumed. [Encoding](../pub/dartc_aarch64/lib/src/encoding.dart)

`adds_sound`, `multiplies_sound` and `divides_sound` prove that a word their checker accepts for registers and a constant computes the operation for every 64-bit input, with wrapping and unsigned division as in `AddI64`, `MulI64` and `UnsignedDivideI64`. `tool/formal.dart` encodes the edges of each form, every power of two and its negation, and 300 constants from a fixed seed, and has Lean decide each checker in its kernel. [Proof](lean/dartc/aarch64/arithmetic.lean)

## Recursion into loops

[`mir.lean`](lean/dartc/optimize/mir.lean) models a MIR function as blocks of definitions that end in a return, a jump or a branch. A call of the function itself runs its first block, and every other operation goes through a relation from an environment and a state to a value and a state. Nothing about that relation is assumed, except that an operation which makes no storage in the frame reads only its inputs. [`heap.lean`](lean/dartc/optimize/heap.lean) adds objects for the constructions. Making an object takes a free address, fields are written and read in place, and nothing leaves the heap. An operation that makes no frame storage runs the same when objects it does not end up holding are added. Both checkers refuse functions that make frame storage, because a loop runs every iteration in one frame. [Rewrites](../pub/dartc_optimize/lib/src)

`accumulators.accepted_returns` proves that a loop `accepts` admits returns the value and state the original returns. `constructions.accepted_returns` proves the same for the loop that makes each object before the next iteration and links it into the field the object before left open. The loop's heap is the original's plus the holder, at any address the original leaves free. Its checker also requires that the store of the call's result into the open field is the field's last, and that a value an arm defines after its call is read only after it is defined. `tool/formal.dart` generates 400 functions of each kind from a fixed seed, rewrites them with `accumulateSums` and `constructInLoops`, and has Lean decide `accepts` for each pair the pass rewrote, in its kernel. [Accumulators](lean/dartc/optimize/accumulators.lean) · [Constructions](lean/dartc/optimize/constructions.lean)
