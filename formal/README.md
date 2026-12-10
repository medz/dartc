# Formal models

A model here proves something about a design for every input or every
interleaving, which tests cannot. A proof is tied to the code by a check, not
by a comment: Lean proves a checker sound, and `tool/formal.dart` runs the
code and makes Lean check what it produces, so a change to the code that the
proof does not cover fails.

| Model | Proves | Checked against |
| --- | --- | --- |
| [`lean/Dartc/Aarch64/ParallelMoves.lean`](lean/Dartc/Aarch64/ParallelMoves.lean) | Sequencing a parallel assignment realizes it, for every finite plan | What `sequenceMoves` in `pub/dartc_aarch64` writes for 264 plans |
| [`tla/Inbox.tla`](tla/Inbox.tla) | The isolate inbox neither loses, repeats nor leaks a message, and closes | The model only: the inbox is in `src/sdk/native/isolate` |

Lean proves algorithms, with bit-vector facts by `bv_decide`. TLA+ models
protocols between threads and isolates, and nothing else.
`tool/setup.dart` pins Lean, Java and the TLA+ tools by version and SHA-256
and installs them into `.dart_tool/tools`; `lean/lean-toolchain` names the
same Lean for editors.

```sh
dart run tool/formal.dart
```

The inbox model also has faults to inject through its `Mutation` constant:
`lockOrder` violates `Drained`, `omitRelease` violates `Ownership` and
`failedWake` violates `Wake`. Set one in a copy of `Inbox.cfg` to see the
counterexample.

## Isolate inbox close and wakeup

TLC explores one registered inbox, one Dart sender, one C sender and one closer. Each sender posts once, so the FIFO holds at most two messages. The model tracks registry and inbox mutex ownership, the wake flag, the number of bytes in the pipe, and who owns each message. The public C API transfers ownership on a successful post and promises that the external-data finalizer will eventually run, including on isolate shutdown. A rejected post leaves ownership with the caller. [Dart native API](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/runtime/include/dart_native_api.h#L105-L129)

| Model transition | Implementation and boundary |
| --- | --- |
| Register, lookup, withdraw | `_share`, `_inboxOf` and `_unshare` protect the registry with its mutex. One published port represents a group of ports withdrawn under that mutex. [Registry](../src/sdk/native/isolate/from_c.dart) |
| Take, unlock registry, enqueue | Dart's `_post` hands protection to the inbox mutex before enqueueing. C's `_postToPort` holds both locks while copying and enqueueing, then drops the inbox lock first. The model gives each sender its actual order. [Dart sender](../src/sdk/native/isolate/inbox.dart) · [C sender](../src/lib/src/lower/native_ports.dart) |
| Wake, receive | The first successful write deposits one byte. Later sends coalesce. A failed write leaves the next sender able to retry. `_takeMessages` detaches the FIFO and consumes the byte when armed. [Inbox](../src/sdk/native/isolate/inbox.dart) |
| Drain, release, finish | After withdrawal, `_closeInbox` takes the inbox mutex before retiring the inbox, then disposes of its detached messages. Pending C external data goes through `_freeFromC`. The spawned isolate closes its inbox before notifying its exit listeners. [Teardown](../src/sdk/native/isolate/inbox.dart) · [External data](../src/sdk/native/isolate/from_c.dart) · [Exit notification](../src/sdk/native/isolate/spawning.dart) |

Successful allocation, distinct port IDs, ordinary mutex exclusion and finite critical sections are host assumptions. Interrupted writes may retry. Other write failures can leave an unsignaled queue until another post, another event or shutdown. Weak fairness applies to enabled sender steps, registration, signaled receives and teardown **after** withdrawal. The owner can stay open indefinitely. TLC checks sender completion, completion after withdrawal and eventual disposition of a signaled message. Native ports with C handlers, copying arbitrary object graphs and kernel memory ordering are outside this bound.

## AArch64 parallel moves

The allocator supplies distinct destinations in registers or aligned eight-byte stack slots. Registers x16 and x17 are reserved. Every source denotes its original 64-bit value or a literal. The result must realize all assignments simultaneously and preserve every other non-scratch location. This contract applies at function entry, calls, CFG edges and return. [Allocation](../pub/dartc_aarch64/lib/src/allocation.dart) · [Sequencer](../pub/dartc_aarch64/lib/src/moves.dart)

The Lean model discards self-copies, places a move once its destination is no longer a source, or saves an original source into x16 and redirects its remaining reads. When no copy is ready, distinct destinations fill the equally long list of sources, so x16 is free. Every step strictly decreases twice the remaining length plus one when x16 is free. Constants have no location reads and the emitter writes them after copies. The theorems establish progress, termination, original source values at all destinations, and preservation of untouched locations for arbitrary finite plans. [Proof](lean/Dartc/Aarch64/ParallelMoves.lean)

`accepted_trace` proves that a sequence `accepts` admits performs the plan and changes nothing public besides its destinations. `tool/formal.dart` writes every plan over two registers and a slot, and 200 larger plans of registers, doubles, slots and constants from a fixed seed, sequences each with `sequenceMoves`, and has Lean decide `accepts` for each pair in its kernel. The emitter encodes exactly what `sequenceMoves` writes, one instruction per write and the constant sequence for a literal.
