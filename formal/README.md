# Formal models

A model here proves something about a design for every input or every
interleaving, which tests cannot. A proof is tied to the code by a check, not
by a comment: Lean proves a checker sound, and `tool/formal.dart` runs the
code and makes Lean check what it produces, so a change to the code that the
proof does not cover fails.

| Model | Proves | Checked against |
| --- | --- | --- |
| [Placement](lean/dartc/lowering/placement.lean) | Each candidate stays in the frame exactly when its address reaches no escaping use | Forward paths in the original MIR, storage chosen by `placeInstances` and a reversal of each decision kind |
| [Call destinations](lean/dartc/lowering/destinations.lean) | Private calls fit in disjoint slices and reference boundaries borrow from the owner | MIR, lowered operands and all instructions of the native caller on each target |
| [Object layouts](lean/dartc/runtime/layout.lean) | Both constant and indexed scans read exactly the declared reference words. Both allocation entries advance by the full object size. Only a caller that initializes every field can receive stale words. | Actual loads and marks across cycles, encoded `HeapLayout` words and grants from both entries on a hit and after reclaiming a dead array |
| [Allocation calls](lean/dartc/isa/allocation.lean) | Each direct call supplies the object width or array length under the target ABI | Caller instructions, relocation, final layout table and the frame reader at the relocated return PC |
| [Contiguous stores](lean/dartc/isa/series.lean) | Adjacent zero stores clear exactly the words in the LIR. | [The emitted leaf functions](../tool/formal_series.dart) bind the values, bases, widths and displacements to the original stores. |
| [Frame index](lean/dartc/runtime/frames.lean) | A bounded scan finds the same plan as the ordered list of return PCs, including misses | Directory and key bytes from `FrameTable` and addresses returned by the emitted lookup LIR |
| [Frame descriptions](lean/dartc/runtime/descriptors.lean) | Slot and register masks, save locations and visits across frames | Plan bytes and root reads by the collector, including corrupt images |
| [Heap instructions](lean/dartc/isa/heap.lean) | Bit scans, shifts, immediate stores and paired initialization preserve their word contracts | AArch64 and System V x64 leaves and the ARM64 clear loop with deliberate encoding errors |
| [Operand uses](lean/dartc/runtime/collection.lean) | Discarded results preserve reads and required actions | Definitions selected by register allocation |
| [Collection](lean/dartc/runtime/collection.lean) | Every reachable object survives an accepted trace | Emitted call maps and reads, marks and contents from the heap services |
| [Linux command stack](lean/dartc/runtime/linux_stack.lean) | The guard lies within the process limit or comes from pthreads. Each acquired descriptor and attribute is released once. | [Driver LIR and calls](../tool/formal_linux.dart) with injected system responses, including errors and a zero descriptor |
| [Single reservation](lean/dartc/runtime/initial.lean) | Across any finite path at most one request executes. A successful mapping contains its header and a failed one receives no writes. | [Actual command and allocator LIR](../tool/formal_initial.dart), with every edge, page arguments, writes, aborts and returned addresses |
| [Free runs](lean/dartc/runtime/spans.lean) | Search finds a fit if one exists. Splitting and draining conserve the original bytes and exclude live storage | Real array allocations, observed bucket loads, next grants and lowered region exits |
| [Linked heap storage](lean/dartc/runtime/runs.lean) | The state fits the mapping. A sole live array keeps its descriptors and maps. An empty root set allows a fresh grant of the entire range | Linked images for both programs and policies on all three targets, plus observed cursor, limit and grant before and after a full collection |
| [Sweep and allocation groups](lean/dartc/runtime/runs.lean) | The sweep advances, group slots separate widths, transfers conserve bytes and clearing excludes the unused gap | Occupancy words, cursor positions, slot loads, grants and arguments passed to `memset` |
| [Allocation group entry](lean/dartc/isa/allocation.lean) | The instructions select the requested row and mask the tag to its column | Every fixed instance and reference allocation through both slot loads |
| [Conditional edges and finalizers](lean/dartc/runtime/lifetime.lean) | Lookup prefers a matching key to an empty slot. Marking closes the reachable graph without self-supporting keys. Offers are optional and unique. Active native obligations are consumed exactly once | Lookup and collector LIR, cleared fields, callback addresses, arguments and charges through two shutdowns |
| [Index checks](lean/dartc/optimize/bounds.lean) | All incoming edges establish the claimed ranges and a folded guard selects the same successor | [MIR before and after simplification](../tool/formal_bytes.dart) |
| [Integer text and decisions](lean/dartc/runtime/text.lean) | Decimal segments round trip, temporary stores fit the frame, logical operands run on their selected edges and large shifts discard every bit. |
| [Command digits](lean/dartc/runtime/parse.lean) | Every byte decodes in the selected radix and every accepted multiplication fits | [LIR control edges, arithmetic and input positions](../tool/formal_parse.dart) |
| [Decimal lines](lean/dartc/runtime/lines.lean) | Removing private views preserves observable steps and their order. Partial writes reconstruct the decimal digits and newline | [Source and transformed MIR, system calls from the emitted writer](../tool/formal_lines.dart) |
| [Repeated output](lean/dartc/runtime/batches.lean) | A signed induction visits exactly the counted inputs. Replacing a terminal send preserves its argument. The written prefixes concatenate to exactly that many lines | [Caller, product MIR, argument checks and requests from the generated command](../tool/formal_batches.dart) |
| [Byte runs](lean/dartc/optimize/scans.lean) and [word loads](lean/dartc/optimize/bytes.lean) | Only the index advances. The first zero or the end stops a run. Every read fits | Actual MIR, lowered reads and widths in the sieve and generated programs |
| [Bit stores](lean/dartc/optimize/strides.lean) and [zero counts](lean/dartc/optimize/counts.lean) | Each checked stride fits, writes select exactly the expected positions and a monotone count covers the suffix | [Source loops and lowered memory traces](../tool/formal_counts.dart) including constant and varying strides |
| [Byte instructions](lean/dartc/isa/bytes.lean) | Both ABIs address the same byte and return the same value. Block placement is a permutation | [Machine code for all argument pairs](../tool/formal_byte_isa.dart) and placement of the sieve and argument loops |
| [Product table rows](lean/dartc/optimize/multiples.lean) | Every earlier product stays covered after skipping marked rows and writing from the diagonal | [Actual MIR rewrites](../tool/formal_multiples.dart) of plain and filtered traversals, including changes to the guards, square and step |
| [Single array allocator](lean/dartc/runtime/soleArray.lean) | Each request fits the reservation or fails. Reuse clears all fields and padding before installing the count | [LIR effects](../tool/formal_sole_array.dart) of both array allocators under all three ABIs, including mapping failure, maximum lengths and a missing clear |
| [Binary storage](lean/dartc/lowering/packed.lean) | Private uses, bounds, search, masks, advancement and population | [MIR uses and LIR memory traces](../tool/formal_packed.dart) for both layouts |
| [Word updates](lean/dartc/isa/updates.lean) | Same effective address, bits read and written, shift and complement | [Final instructions](../tool/formal_updates.dart) with aliased and distinct argument positions |
| [Population count](lean/dartc/isa/population.lean) | Both targets count the same bits and the spill sequence restores RAX | [Final code](../tool/formal_updates.dart) for six argument locations and a register-pressure case |
| [Unused tests and contexts](lean/dartc/optimize/pruning.lean) | Every returning execution keeps its result and state. An unread context can be zero | [Actual callback operands and pruned MIR](../tool/formal_pruning.dart) |
| [Tail calls](lean/dartc/optimize/walks.lean) | A returning traversal gives the same result and effects after loop conversion | The fresh entry and the original and rewritten definitions and transfers |
| [Walking links](lean/dartc/optimize/chains.lean) | The loop receives the actual link and the other arguments on either edge | Original field reads and the guard and transfers of the lowered loop |
| [Bounded lengths](lean/dartc/lowering/inputs.lean) | Every arrival satisfies the bound and the byte product fits a signed word. A refill keeps the tail in the register used by the link store | [MIR arguments, grant bytes and machine continuations](../tool/formal_inputs.dart) |
| [Level construction](lean/dartc/lowering/layers.lean) | Each parent owns a distinct group of earlier nodes. Following first children takes one step per level and preserves the complete wrapping sum. | [The binding](../tool/formal_layers.dart) checks the source arms, caller instructions, writes, read path, identities and results. |
| [Batched chains](lean/dartc/optimize/chains.lean) | Filling successive grants produces the recursive chain | Construction MIR and the grants, result and words from lowered LIR |
| [Scalar call trees](lean/dartc/optimize/scalars.lean) | Accepted control and call edges descend and ordinary callees fit in the declared stack bound | MIR and frame bounds returned by `scalarWork` |
| [Native service frames](lean/dartc/optimize/scalars.lean) | Every active chain of accepted calls fits its entry bound | Service LIR, `callFrameBounds` and emitted heap frames |
| [Tail returns](lean/dartc/optimize/tails.lean) | Returning a result directly instead of passing it to a return block preserves the result and state | Conditional recursion before and after `MirFunction.optimize` |
| [Void exits](lean/dartc/optimize/voidExits.lean) | Returning an already produced null word keeps the call, arguments, result and state | The display caller and its sink before and after optimization, with the unlinked transfer instruction for each target |
| [Private registrations](lean/dartc/optimize/scopes.lean) | At the unique normal exit the survivor list equals that of a registry processing each detach in order | Six stores, exact roots, charges, lexical uses and release calls from the [resource callers](../tool/formal_scopes.dart) |
| [Factory calls](lean/dartc/optimize/products.lean) | Expanding a factory preserves evaluation order, operands and result under arbitrary assignment of operation results | Two [user calls](../tool/formal_projection.dart) and their actual expansions before placement |
| [Local words](lean/dartc/optimize/localWords.lean) | Last writes and known native symbols give the same effect trace for arbitrary input values | [Placed bodies](../tool/formal_projection.dart), indirect and direct calls, private cells and fields |
| [Independent calls](lean/dartc/optimize/parallel.lean) | Evaluating independent calls from one snapshot agrees with serial execution | Original MIR and the entire replacement from `ParallelCalls.schedule` |
| [Range sums](lean/dartc/optimize/reductions.lean) | For the same term and invariant values, partitioning a nonnegative countdown preserves the folded word | Original and specialized MIR from `sumRange` for three guards, both seed positions and up to two captures |
| [Adjacent sums](lean/dartc/optimize/differences.lean) | At a positive bound the difference is the last term, preserving observable operations and their arguments | `LeafInliner.inlineDifferences` on callback and finalizer calls, all three guards, both seed positions and invariant terms |
| [Native batches](lean/dartc/runtime/ranges.lean) | A claim makes progress, accepted slices cover each index once, wrapping sums commute, split copies cannot overwrite a source byte and team size respects demand and limits | Observations of the scheduler, worker entries and transfer LIR |
| [Thread lifetime](Threads.tla) | In the explored interleavings each claim has one owner, the caller waits for all publications and shutdown either joins every worker or aborts on a failed join | Claim, join and abort traces of the interpreted native services |
| [Unsigned comparison](lean/dartc/isa/unsigned.lean) | Subtraction flags give word order, including a reversed comparison. | [Complete A64 and x64 bodies](../tool/formal_word_isa.dart) returning a bit, selecting a word or branching |
| [Frame exits](lean/dartc/isa/returns.lean) | Save locations, page steps and both relative jumps to the restores | Function bytes and call-site maps on both ISAs |
| [Native instruction encoding](lean/dartc/isa/encoding.lean) | A64 logical operations apply the requested mask, local branches reach their labels and x86-64 LEA computes the requested address | Instruction bytes, symbols, relocations and the offset map from the ISA assemblers |
| [Signed division](lean/dartc/isa/quotient.lean) | A rounded reciprocal gives the truncating quotient and signed remainder for every 64-bit dividend. Sign correction gives the Euclidean remainder | A64 words through remainder adjustment and x86-64 bytes through division |
| [Scaled addresses](lean/dartc/optimize/reader.lean) | A signed stride selects the same address modulo 2⁶⁴ | Complete AAPCS64 ADD and SUB leaves and System V LEA leaves with a scaled index or signed IMUL immediate |
| [Field products](lean/dartc/optimize/reader.lean) | Multiplying by the selected word gives the wrapped product of the two fields | Complete System V x64 leaves with a base or scaled index, either factor order and signed displacements |
| [Scalar initializers](lean/dartc/optimize/initialization.lean) | Expanding a write-only prefix preserves its heap effect. Publication covers every field | Local and imported constructors, actual LIR stores and mutations of field offsets, values, receivers and clearing |
| [Inlined field readers](lean/dartc/optimize/leaf.lean) | Expanding a straight-line scalar leaf preserves the caller's result for every input and fixed heap | Local and imported MIR before and after `LeafInliner.inline` and mutations of the expanded body |
| [x86-64 word selection](lean/dartc/x86_64/selection.lean) | A conditional move selects the requested word after a wrapping sum, and an immediate right shift implements unsigned division by a power of two | Complete leaves from `compileFunction` and mutations of their instruction bytes |
| [Private arrays](lean/dartc/optimize/privateBytes.lean) and [shared text](lean/dartc/object/folding.lean) | Only byte indexing uses the storage. Shared bodies have identical code, references and roots and admit only direct calls | [Sieve MIR, native fragments and assembled sections](../tool/formal_folding.dart) on all three targets |
| [ARM64 relocations](lean/dartc/object/relocations.lean) | Moving a scaled immediate into a relocation preserves the address and all other instruction bits | The text and relocations from `TextSection.assemble` and the words from `linkedText` |
| [ELF imports](lean/dartc/object/relocations.lean) | The executable retains libc once and retains libm exactly when required | Dynamic entries read from linked Linux ARM64 and x64 images |
| [`lean/dartc/aarch64/parallel_moves.lean`](lean/dartc/aarch64/parallel_moves.lean) | Sequencing a parallel assignment realizes it, for every finite plan | What `sequenceMoves` in `pub/dartc_isa` writes for 264 plans |
| [`lean/dartc/aarch64/arithmetic.lean`](lean/dartc/aarch64/arithmetic.lean) | An accepted ADD, SUB or UBFM adds, multiplies or divides by its constant, for every input | What `addConstant`, `shiftLeft` and `shiftRight` in `pub/dartc_aarch64` write for 434 constants |
| [`lean/dartc/aarch64/control.lean`](lean/dartc/aarch64/control.lean) | A block's code, run from where it starts, reaches the start of a successor its condition allows, in the state the checker describes there, or restores the frame and leaves, for every input, where calls keep the frame words they are not lent | What `FunctionEmitter` in `pub/dartc_aarch64` writes for 300 functions, and the same code with each control-flow rule broken |
| [`lean/dartc/optimize/accumulators.lean`](lean/dartc/optimize/accumulators.lean) | A loop that carries the sum returns what a function that adds to its own calls returns | What `accumulateSums` in `pub/dartc_optimize` writes for 139 functions |
| [`lean/dartc/optimize/constructions.lean`](lean/dartc/optimize/constructions.lean) | A loop that links each object into the one before returns what a function that builds objects around its own calls returns, with the same heap and one more object | What `constructInLoops` in `pub/dartc_optimize` writes for 126 functions |
| [`lean/dartc/optimize/regions.lean`](lean/dartc/optimize/regions.lean) | A function that stores into no parameter gives no object it was handed a new reference, and what a stretch of calls to such functions makes is garbage when the stretch ends | What `storedParameters` and `regions` in `pub/dartc_lowering` find in 200 programs |
| [`lean/dartc/runtime/io_queue.lean`](lean/dartc/runtime/io_queue.lean) | Only the eligible prefix can run; cancelling deferred work leaves the prefix intact, and retrying appends deferred work | Four traces of the actual `IoQueue`, including both cancellation cases and requeue |

Lean proves algorithms, with bit-vector facts by `bv_decide`. A protocol
between threads gets a TLA+ model when `pub/` implements it, with its
execution traces checked against the model. `tool/setup.dart` pins Lean and
TLC by version and SHA-256 and installs them into `.dart_tool/tools`.
`lean/lean-toolchain` names the same Lean for editors. TLC needs `java` on
the path.

```sh
dart run tool/formal.dart
```

## Heap and stack maps

The [collection binding](../tool/formal_collection.dart) checks emitted
calls, frame locations and collection traces. The [descriptor binding](../tool/formal_descriptors.dart)
checks the encoded table. Counterexamples change a slot, a save location,
a live root or a barrier while keeping the other observations intact.
The [lifetime binding](../tool/formal_lifetime.dart) checks weak reachability,
detach, notification and native release. The native tests exercise the
platform call boundaries beyond these models.

## Native call groups and ranges

[Threads.tla](Threads.tla) checks interleavings using traces from the
[emitted thread services](../tool/formal_threads.dart). The models assume
the platform's mutex, condition variable and thread contracts. Native
tests run the real workers and verify owner-only operations and joins.

## Scalar initializers

[The binding](../tool/formal_initialization.dart) takes the field writes
from the real constructor in [wide](../test/collection/wide.dart) and from
calls with permuted arguments. It compares their ordered effects with the
expansion and with the word stores at payload offsets in LIR.
`initialization.preserves` quantifies over the incoming heap and parameters.
A subsequent write to the same field supersedes a default store when the
receiver has not been read or exposed. A return must also initialize every
unwritten slot. In the longer block the check ends at the first instruction
of the continuation. SSA verification supplies unique definitions.
The check assumes the fresh allocation succeeds. Calls, reference stores
and reads in the prefix make the certificate fail.

## Inlined field readers

Ordinary calls copy the leaf's definitions and use the result directly.
The [binding](../tool/formal_leaf.dart) exercises the cost boundary with
two field reads and a product. `leaf.accepts_sound` interprets both the
call and its expansion with symbolic inputs. Equal terms evaluate to the
same word for any input values and heap. The binding verifies SSA first.
This covers unary leaves with scalar reads, addition and multiplication
and a straight-line continuation. It assumes valid field accesses and
excludes writes, frame storage and tail calls.

## Indexed field reads

[The binding](../tool/formal_leaf.dart) compiles address calculations
and loads. The [reader checker](lean/dartc/optimize/reader.lean)
proves in `selects_sound` that scaled subtraction works for arbitrary
64-bit operands from each ABI. It decodes the shift count or sign-extended
immediate and checks the input registers, result register and return.
For an adjacent AArch64 load, `armLoad_sound`
checks the base, index and byte or word scale against the LIR address.
On x64 an adjacent load can consume the address directly. `loads_sound`
decodes the source and width of the index, its sign, the SIB byte and
displacement. Inserting a wide load in place of a tag load fails. A tag
uses only the low 32 bits even after a collection changes the header.
`multiplies_sound` uses that decoder for the memory operand of IMUL.
The emitter folds a single-use load only if the other factor already
occupies the result register. The checked leaves use RDI for the base,
RSI for an argument index or a loaded tag and RAX for the first field
and the product. The model assumes readable words and the low 64 bits
of the signed product. A package test keeps the loaded field live.
For every heap it reads the same word with either a register argument or a
tag loaded into the result register.

## x86-64 word selection

[The binding](../tool/formal_x64.dart) compiles LIR functions with the
System V integer argument registers. `selects_sound` decodes the LEA into
RAX, TEST, register CMOV and RET. For all input words, the test observes
the wrapped sum's sign or zero bit, including when the selected operand
already occupies the result register. `divides_sound` checks the copy
from RDI, logical shift count and return against unsigned word division.
The checker covers these leaves. It assumes the ABI's entry registers
and does not model calls, memory or the loader.

## Native parallel moves

The allocator supplies distinct destinations in registers or aligned eight-byte stack slots. The two scratch locations map to x16 and x17 on AArch64 and R10 and R11 on x64. Every source denotes its original 64-bit value or a literal. The result must realize all assignments simultaneously and preserve every other non-scratch location. This contract applies at function entry, calls, CFG edges and return. [Allocation](../pub/dartc_isa/lib/allocation.dart) · [Sequencer](../pub/dartc_isa/lib/moves.dart)

The Lean model discards self-copies, places a move once its destination is no longer a source, or saves an original source into x16 and redirects its remaining reads. When no copy is ready, distinct destinations fill the equally long list of sources, so x16 is free. Every step strictly decreases twice the remaining length plus one when x16 is free. Constants have no location reads and the emitter writes them after copies. The theorems establish progress, termination, original source values at all destinations, and preservation of untouched locations for arbitrary finite plans. [Proof](lean/dartc/aarch64/parallel_moves.lean)

`accepted_trace` proves that a sequence `accepts` admits performs the plan and changes nothing public besides its destinations. `tool/formal.dart` writes every plan over two registers and a slot, and 200 larger plans of registers, doubles, slots and constants from a fixed seed, sequences each with `sequenceMoves`, and has Lean decide `accepts` for each pair in its kernel. The check stops at the ordered moves, before each emitter encodes its instructions.

## AArch64 constant operands

An addition of a constant becomes one ADD or SUB when 12 bits of its magnitude, shifted by 12 or not, encode it; a subtraction adds the negation. A multiplication by two to the `k` becomes LSL by `k`, and an unsigned division by it LSR by `k`, both aliases of UBFM. The model decodes the 64-bit forms of ADD and SUB (immediate) and UBFM as the Arm architecture defines them, so LSL and LSR follow from UBFM's fields rather than being assumed. [Encoding](../pub/dartc_aarch64/lib/src/encoding.dart)

`adds_sound`, `multiplies_sound` and `divides_sound` prove that a word their checker accepts for registers and a constant computes the operation for every 64-bit input, with wrapping and unsigned division as in `AddI64`, `MulI64` and `UnsignedDivideI64`. `tool/formal.dart` encodes the edges of each form, every power of two and its negation, and 300 constants from a fixed seed, and has Lean decide each checker in its kernel. [Proof](lean/dartc/aarch64/arithmetic.lean)

## ELF dependencies

The caller supplies the ABI requirement of each import. A closed libc
service needs only libc. A math call or a dynamic lookup needs the full
search list. [The binding](../tool/formal_relocations.dart) links calls
to both kinds of symbols, reads PT_DYNAMIC and maps DT_STRTAB through
the load segments to find the actual DT_NEEDED names. The proof assumes
the ELF64 reader and the target's [glibc ABI](https://sourceware.org/pipermail/libc-announce/2021/000032.html).
It checks the dependencies of executables. Shared libraries keep both.

## AArch64 load and store relocations

`accepted_address` proves that clearing the unsigned immediate and recording
its byte offset preserves the instruction outside that field. With the ADRP
register holding the symbol's page, the linked load or store reaches the
symbol plus the original offset, even across a 4 KiB boundary. The checker
assumes a valid unsigned-offset instruction and the supplied address of its
symbol. It checks both relocation sites after a prefix, their kinds and
symbols, the byte addend and the linked low word. The platform loader and
external object linkers are outside the model.

## AArch64 control flow

`FunctionEmitter` lays out blocks in order and falls through to the next one. It fuses a comparison into the branch that tests it, keeps the flags when a comparison tests the operands the last one tested, inverts a branch whose taken edge alone moves values, tests against zero with CBZ and CBNZ, threads a branch through blocks that only jump, shares one epilogue among returns, and returns early through a guard before the frame is built, also where the early block jumps to a block that only returns. [Emitter](../pub/dartc_aarch64/lib/src/emitter.dart)

The model decodes the A64 words the emitter writes for control flow, comparisons, moves, loads and stores relative to SP, and the prologue and epilogue, with NZCV and condition codes as the Arm architecture defines them. Memory holds a word at each address. Every other word may write its destination register and nothing else. A call may change x0 to x18, x30, the flags and any memory but the caller's saved registers, spill slots and frame record, whose offsets from the frame's base the emitter reports. The checker requires SP to be at that base at every call. The buffers a function lends its callees lie between them and above them, so a call may change them. The checker follows each block's code symbolically, in terms of the registers and frame words at the function's entry, and learns the block's condition from each branch it passes. Where a branch tests a comparison or a value against zero, it reads the allocator's assignment to tie the flags to the LIR values.

`block_sound` proves that from where a block's code starts, in any state the checker describes for it, every run reaches the start of a successor the condition allows in the state described for that successor, or a return or tail call with x19 to x30 and SP as they were at the entry, as long as the allocator keeps each value where it says at the words the checker read. `entry_start` and `entry_agree` prove that the entry block's code starts at the first word, in a state the checker describes. `tool/formal.dart` emits 300 functions from a fixed seed, some of which lend frame buffers to their calls, breaks each rule in copies of their code, and has Lean decide in its kernel that `accepts` admits every function and refuses every broken copy. [Proof](lean/dartc/aarch64/control.lean)

The proof covers which block runs next, not what values reach it. That the moves on an edge pass that edge's arguments, and that a return leaves its value in x0, is not proved; the parallel moves' proof covers only that a plan, once chosen, is carried out. Selects, paired heap accesses and region releases are not modelled yet.

## Recursion into loops

[`mir.lean`](lean/dartc/optimize/mir.lean) models a MIR function as blocks of definitions that end in a return, a jump or a branch. A call of the function itself runs its first block, and every other operation goes through a relation from an environment and a state to a value and a state. Nothing about that relation is assumed, except that an operation which makes no storage in the frame reads only its inputs. [`heap.lean`](lean/dartc/optimize/heap.lean) adds objects for the constructions. Making an object takes a free address, fields are written and read in place, and nothing leaves the heap. An operation that makes no frame storage runs the same when objects it does not end up holding are added. Both checkers refuse functions that make frame storage, because a loop runs every iteration in one frame, and loops that define a value twice. [Rewrites](../pub/dartc_optimize/lib/src)

`accumulators.accepted_returns` proves that a loop `accepts` admits returns the value and state the original returns, for a semantics in which an addition adds its inputs and a literal is its bits, neither changing the state; `Local` alone does not give that. `constructions.accepted_returns` proves the same for the loop that makes each object before the next iteration and links it into the field the object before left open. The loop's heap is the original's plus the holder, at any address the original leaves free. Its checker also requires that the holder has the shape of an arm's object, that the store of the call's result into the open field is the field's last, and that a value an arm defines after its call is read only after it is defined. `tool/formal.dart` generates 400 functions of each kind from a fixed seed, rewrites them with `accumulateSums` and `constructInLoops`, and has Lean decide `accepts` for each pair the pass rewrote, in its kernel. [Accumulators](lean/dartc/optimize/accumulators.lean) · [Constructions](lean/dartc/optimize/constructions.lean)

## Regions

[`regions.lean`](lean/dartc/optimize/regions.lean) models programs of MIR functions whose values are references or scalars, as MIR types them. Objects live on a heap. Making one takes a free address, a write changes one field, and a write MIR does not type as a reference stores a scalar. Arithmetic, comparisons and literals make scalars, and a call that MIR does not type as returning a reference returns a scalar. Other operations store no reference into an object, except calls through closures, calls of functions without bodies and writes of library variables, which may do anything. Cells are left out because they hold only scalars.

`stores_kept` proves that a function `storesOk` admits, for the parameters `storedParameters` finds, gives no object that existed when it was called a reference it did not hold, unless the object is an argument for one of those parameters. `region_garbage` builds on it for the functions that store into no parameter. At the end of a stretch `regionOk` admits, the objects that existed at its start hold only references to each other. Of the frame's values, only those the stretch made name objects made since, and nothing after the stretch reads them. So the frame, the objects older than the stretch and every caller reach nothing it made. `tool/formal.dart` generates 200 programs from a fixed seed and has Lean decide both checkers on what `storedParameters` and `regions` find. Regions are found as if every call could collect and none gave back. Those two sets only remove stretches, so they cannot make a region wrong.

The proof stops at garbage. That moving the cursor back gives back exactly what was made since the mark, or since the last collection when one ran during the stretch, is the allocator's contract with lowering. That reusing garbage is safe is what every collection relies on. [Regions](../pub/dartc_lowering/lib/src/regions.dart)


## I/O queue prefix

The model uses separate lists for eligible and deferred requests. A new turn
joins them; a run can remove only from the eligible list, and a retry appends
to the deferred list. Cancelling removes the first matching request, without
changing the other list. `accepts_sound` ties each accepted observation to that
model. The runner reads the pending requests and poll limit from the real
queue, and records which request ran. It exercises cancellation on either
side of the boundary and attempts to run a new or requeued request before
the next turn. It does not model descriptor readiness, event ordering, or
the timing of the outer event loop.
