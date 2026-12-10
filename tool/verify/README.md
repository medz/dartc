# Formal verification

Each model here is checked against what dartc actually emits or does: a
native replay, the instruction trace in an object, or the object's bytes. A
model without that link would only document a design. Each directory holds a
model and the Dart driver that checks it; `support.dart` is what the drivers
share. The default test suite needs none of these toolchains.

| Directory | Model | Checked against |
| --- | --- | --- |
| `inbox/` | TLA+ isolate inbox protocol | a native replay of its counterexample |
| `moves/` | Lean parallel assignment | the loop edge LLVM reads from the object |
| `smt/` | SMT-LIB A64 semantics | the emitted `step` and type test leaf |

Randomized programs that compare compiled output with the official `dart`
are tests, not models: see `test/driver/ssa_properties_test.dart` and
`test/driver/runtime_types_test.dart`.

## Isolate inbox close and wakeup

TLC explores one registered inbox, one Dart sender, one C sender and one closer. Each sender posts once, so the FIFO holds at most two messages. The model tracks registry and inbox mutex ownership, the wake flag, the number of bytes in the pipe, and who owns each message. The public C API transfers ownership on a successful post and promises that the external-data finalizer will eventually run, including on isolate shutdown. A rejected post leaves ownership with the caller. [Dart native API](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/runtime/include/dart_native_api.h#L105-L129)

| Model transition | Implementation and boundary |
| --- | --- |
| Register, lookup, withdraw | `_share`, `_inboxOf` and `_unshare` protect the registry with its mutex. One published port represents a group of ports withdrawn under that mutex. [Registry](../../src/sdk/native/isolate/from_c.dart) |
| Take, unlock registry, enqueue | Dart's `_post` hands protection to the inbox mutex before enqueueing. C's `_postToPort` holds both locks while copying and enqueueing, then drops the inbox lock first. The model gives each sender its actual order. [Dart sender](../../src/sdk/native/isolate/inbox.dart) · [C sender](../../src/lib/src/lower/native_ports.dart) |
| Wake, receive | The first successful write deposits one byte. Later sends coalesce. A failed write leaves the next sender able to retry. `_takeMessages` detaches the FIFO and consumes the byte when armed. [Inbox](../../src/sdk/native/isolate/inbox.dart) |
| Drain, release, finish | After withdrawal, `_closeInbox` takes the inbox mutex before retiring the inbox, then disposes of its detached messages. Pending C external data goes through `_freeFromC`. The spawned isolate closes its inbox before notifying its exit listeners. [Teardown](../../src/sdk/native/isolate/inbox.dart) · [External data](../../src/sdk/native/isolate/from_c.dart) · [Exit notification](../../src/sdk/native/isolate/spawning.dart) |

Successful allocation, distinct port IDs, ordinary mutex exclusion and finite critical sections are host assumptions. Interrupted writes may retry. Other write failures can leave an unsignaled queue until another post, another event or shutdown. Weak fairness applies to enabled sender steps, registration, signaled receives and teardown **after** withdrawal. The owner can stay open indefinitely. TLC checks sender completion, completion after withdrawal and eventual disposition of a signaled message. Native ports with C handlers, copying arbitrary object graphs and kernel memory ordering are outside this bound.

```sh
dart tool/verify/inbox/check.dart /path/to/tla2tools.jar
dart tool/verify/inbox/replay.dart
```

Use the official TLC v1.8.0 jar and Java, optionally setting `JAVA` to its executable. The driver verifies the jar's SHA-256. The current model explores 118 distinct states. Unlocking the registry too early violates the drain invariant. Marking a failed pipe write as armed violates the wake invariant. Omitting disposal of a detached C message violates ownership. [TLC release](https://github.com/tlaplus/tlaplus/releases/tag/v1.8.0) · [Model](inbox/Inbox.tla)

The native replay follows the last counterexample. A C pthread posts external data and joins while the receiving Dart isolate is still in FFI. The isolate exits before dispatch. Its parent waits for the exit message, then a second pthread posts to the withdrawn port. The first post succeeds, the second is refused, and the finalizer runs once. Omitting the pending release in a temporary SDK changes the count to zero. The payload uses static storage so the callback counts releases directly. The existing native heap-growth test still covers retention across many isolate lifetimes. [Replay](inbox/replay.dart) · [Heap-growth test](../../test/driver/isolate_inbox.dart)

## AArch64 parallel moves

The allocator supplies distinct destinations in registers or aligned eight-byte stack slots. Registers x16 and x17 are reserved. Every source denotes its original 64-bit value or a literal. The result must realize all assignments simultaneously and preserve every other non-scratch location. This contract applies at function entry, calls, CFG edges and return. [Allocation](../../pub/dartc_aarch64/lib/src/allocation.dart) · [Emitter](../../pub/dartc_aarch64/lib/src/emitter.dart)

The Lean model discards self-copies, places a move once its destination is no longer a source, or saves an original source into x16 and redirects its remaining reads. When no copy is ready, distinct destinations fill the equally long list of sources, so x16 is free. Every step strictly decreases twice the remaining length plus one when x16 is free. Constants have no location reads and the emitter writes them after copies. The theorems establish progress, termination, original source values at all destinations, and preservation of untouched locations for arbitrary finite plans. [Proof](moves/ParallelMoves.lean)

A second theorem checks the actual instruction trace independently of move order. The fixture takes the assignment from the allocator and passes the same LIR through `compileFunction` and the Mach-O writer. LLVM locates the conditional loop edge and disassembles its instructions. The checker models register copies, stack loads/stores and contiguous 64-bit literal construction, including the x17 used for slot-to-slot moves. Lean checks the final symbolic values and all visible writes. Unsupported instructions stop the check. The proof covers these scheduling rules and the checked trace. Other compiler outputs need their own trace for an artifact-specific claim. [Fixture](../../pub/dartc_aarch64/tool/parallel_moves.dart) · [Trace checker](moves/check.dart)

```sh
dart tool/verify/moves/check.dart /path/to/lean
```

Run on macOS ARM64 with Xcode command-line tools and Lean 4.34.1. The fixture has 30 destinations and a 200-byte edge in a 1,048-byte object. Independently omitting a register restore, omitting a stack restore or moving a constant before its last read makes the certificate reject the emitted bytes. The same mutated objects also give wrong native checksums when the edge is taken. The zero-iteration input remains a control. The proof uses Lean's standard library. [Lean release](https://lean-lang.org/doc/reference/latest/releases/v4.34.1/)

## Emitted arithmetic and type tests

Z3 reads the A64 code of `step` in both MIR modes of the `integer_steps`
fixture, from the actual argument registers to the return, and proves it
returns the Dart sum, which wraps at 64 bits, for every pair of inputs.
Exchanging MI and PL for LT and GE in the emitted condition gives a
counterexample. For the runtime type test, Z3 proves the ordered tag
partition and the three-word comparison leaf, whose whole object equals an
independently written control. Two mutated leaves give counterexamples.

```sh
dart run test/support/compiler.dart
dart tool/verify/smt/check.dart /path/to/z3
```

Run on macOS ARM64 with Xcode command-line tools and Z3 4.

## Cost and when to rerun

On a macOS ARM64 development machine the four TLC runs together took 1.6 seconds with the 4.5 MB jar already present. Building and executing both native inbox variants took 14.8 seconds. The move proof, disassembly, four links and native calls took 2.4–2.9 seconds with Lean installed. Its cold toolchain download is 562 MB and expands to about 2.7 GiB.

The verification workflow runs every driver when a pull request changes a
model, its driver, or the compiler and runtime sources they check, and can
also run manually. A change to the locking, notification or teardown protocol
calls for checking the transition mapping and replay. A change to the
allocator's scratch policy, move instruction set or frame layout calls for
checking the model and decoder together. [Workflow](../../.github/workflows/verify.yml)
