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
| [Contiguous stores](lean/dartc/isa/series.lean) | Vector lanes preserve field order. A final scalar store clears exactly one word. | [The emitted leaf functions](../tool/formal_series.dart) bind the values, bases, widths and displacements to the original stores. |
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
| [Reading by class tag](lean/dartc/optimize/reader.lean) | A tag comparison or an exact pair selects the same operands and operation | Dispatch MIR, the projection from the leaf inliner and its lowered loads |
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

## Integer text and decisions

[The trace](../tool/formal_text.dart) observes the returned view of each
decimal call, the final byte sequence and every store offset and width.
The checker parses the segments from bytes against the input words and
requires the original literal order. The suffix bound leaves a complete
conversion buffer at each step. The LIR interpreter assumes unaligned
little-endian access, a valid stack and the normal nonescaping lifetime of
a borrowed view. The source cases include a call in each short-circuit
operand and a caught negative count. The shift identity covers every
nonnegative word. At each tested source body the word-only stack bound
is checked against both emitted prologues before and after optimization.
These frame observations rely on the interval allocator reusing spill slots
and on comparisons remaining in their defining block.

[Decimal lines](lean/dartc/runtime/lines.lean) checks that no transfer or
other operation observes a removed view. All block paths advance, so a
conversion cannot move into a loop. It assumes well-formed SSA and
the value relation established by decimal conversion. At the write site
the LIR interpreter records the descriptor, the requested bytes and the
successful prefix at each attempt. It supplies interrupted writes, short
writes and a full pipe followed by readiness. The checker requires every
retry to name exactly the unwritten suffix. The operating system's
eventual readiness and its handling of permanent failures are outside the
theorem. The binding checks the frame bounds and the poll arguments.

[Void exits](lean/dartc/optimize/voidExits.lean) treats the external
writers as effectful operations that return zero on normal completion.
An uncaught error terminates this command. Null is a pure zero word.
For an internal callee the checker proves the zero result from its MIR
return sites. It follows every surviving edge, preserving calls and their
arguments even when an exit block becomes unreachable. The binding uses
the user display function and a private writer with both local and shared
exits. It checks the target symbol and the single unlinked branch and
rejects a linking call. The ABI defines the effect on the return address.
Service error handling, link displacements and the separate batched entry
are outside this theorem.

For [repeated output](lean/dartc/runtime/batches.lean), the binding reads
the two user functions of [the native test](../test/parallel/output.dart)
and supplies a private decimal sink. It varies the start, stride, bound
and input. The checker recognizes the caller with one unchanged argument
and checks that the producer retains all operations preceding the final
send, returning the operand of that send. It assumes ordinary SSA
verification, immutable argument bytes and deterministic scalar
operations on fresh local storage. The private call graph and the
range test are compiler preconditions. The binding challenges both
changing arguments and a value escaping the unsigned range.

The reciprocal division proof covers every unsigned 32-bit input.
The suffix lemmas cover reuse for any shorter final batch. The trace
executes the actual command, producer, parser and writer LIR. It
counts invocations between flushes, checks argument addresses and
values, and records the requested and accepted bytes. The checker
proves their concatenation and terminal grouping. Native tests exercise
the separate error exits. These results assume the target ABI and
eventual progress of the descriptor.

## Command arguments and loops

`command.borrowed` checks the two loads and absence of writes in the
lowered argument access. The index has passed its range check and the
caller owns the descriptor and vector. The binding exercises dynamic
and constant indices on both sides of the scaled load limit.

[Command parsing](lean/dartc/runtime/arguments.lean) compares the returned
word with an unbounded interpretation of the signed numeral. It proves
the overflow cutoffs and that further digits cannot repair overflow.
[The digit loop](lean/dartc/runtime/parse.lean) checks both classification
edges for every input byte. Unsigned offsets exclude bytes below the
first digit and letters in base ten. For each accumulator and valid digit
the quotient and remainder tests accept precisely the unbounded updates
within the limit. The binding checks both incoming tuples, the first load,
the decision operands and destinations, and the next address, byte and
updated word on the back edge. Its grammar
covers the loop's decisions and update. The service trace covers the rest.
[The trace](../tool/formal_arguments.dart) runs the actual argument and
parse services. It checks the selected pointer, every load through the
terminator and the output word on success and failure. The ABI provides a
valid vector of NUL-terminated arguments. String decoding outside this
restricted use is beyond the proof.

[The source binding](../tool/formal_iteration.dart) resolves user libraries
and checks the inlined arithmetic consumed at each callback site against
the original body and argument order. SSA gives each projected record
field a stable definition. The checker also sees the actual scalar worker
from the native loop test. The signed comparison makes the distance to
the invariant bound a decreasing unsigned word. Swapping operands or
omitting the increment invalidates the certificate.

[Fresh numbers](lean/dartc/optimize/blocks.lean) checks the block and
value limits before and after rewriting a tail call. The [binding](
../tool/formal_chains.dart) supplies the actual parameters, definitions
and block IDs. Each limit must exceed every ID in its set. A positive
limit must also have a predecessor in that set. This works with gaps
and with a fresh entry before blocks that have smaller IDs.

[Affine updates](lean/dartc/optimize/affine.lean) checks the preheader,
test, step and rewritten edge of the two historical callback loops and
generated recurrences. [The binding](../tool/formal_affine.dart) emits
their MIR operands. Lean reconstructs both expressions and checks a
power computed from the high end of the trip count. `affine.checked`
proves that the result and final counter are reachable by serial signed
steps and the exit test is false, for every initial word. The proof
projects the low bits through each operation and checks the upper bits
separately at exit. Changing any emitted literal in the historical cases
must fail the check.

[Unused tests](lean/dartc/optimize/pruning.lean) checks the complete
MIR before and after removing unused tests. Every surviving input, including
both branch edges, must have a retained definition. The proof projects
executions through jumps and recursive calls. Abstract steps read only
their operands and the state. Integer literals and comparisons leave that
state unchanged. The binding gives every opaque operation its own identity.
It also follows each historical closure argument from the entry to the
callback. Lean checks the zero producer and proves that any supplied
context has the same observable result in that body. The capture analysis
and the language's permission to share equivalent functions are separate
frontend obligations.

## Sharing private code

`folding.body_sound` reads each function back at its actual symbol offset.
Relocations sit inside the half-open instruction interval. A return PC
can equal its upper bound. The checker compares these slices with the
input fragments, including symbol names, addends, stack slots, registers
and the saved register map. `separate_or_identical` gives disjoint intervals
or the same start and identical inputs. `no_address` restricts all uses of
a shared symbol to calls at offset zero. `encoding.branch_sound` decodes
both linked call instructions and checks their common destination.

The driver supplies the private names of a closed program. This assumes
no additional references from outside its text, unique symbols and valid
instruction boundaries. The sieve fragments have normalized page offsets.
The separate relocation checks cover clearing encoded memory offsets.

## Local byte arrays

`byteStorage.no_transfer` and `only_indexed` check every use of the private
array bases in the two sieve functions before optimization. The base never
enters a terminator, a call, a store as data or a tag query. This uses SSA
dominance and the semantics of indexed byte operations, which neither
publish their receiver nor return it. The element type remains a frontend
check.

`bounds.checked` uses the definitions and both transfers of each original
branch. It interprets comparisons as signed, handles zero tests and binds
edge arguments simultaneously. At the entry, no facts are given. A
successful allocation establishes a length in the nonnegative half below
2^62. [The allocator binding](../tool/formal_heap.dart) checks the exact
limit for each stride, the over-capacity exit, zero filling, byte stores,
reads and neighboring words. The index proof assumes verified SSA
dominance and the equations for the operations it interprets. It checks
that all effectful operations in retained blocks stay in order. Each join
can lose only a finite number of facts.

`scan.through` reconstructs the unique path to the load. `scan.back` follows
the nonzero arm using symbolic expressions, including the other loop
parameters. An escape or a nonliteral store rules out the flag shortcut.
The proofs assume a local array has no aliases except those carried by
MIR uses. `bytes.first` ranges over arbitrary 64-bit words. `bytes.batch`
relates each whole word to serial steps, and `bytes.checked` checks the
observed reads and result of the actual LIR, including an empty range.
The machine checks decode final instruction bytes using argument
positions from the two calling conventions. They cover the emitted
operands separately from the register allocator and branch proofs.

`strides.checked` reconstructs the original store path through blocks
with a single incoming edge. It uses the same range and local list
obligations as the scan. `strides.progress` covers the signed addition
and distinguishes positive strides from zero-stride repetition.
`strides.verified` checks the entire list and the exact sequence of
one-byte writes from lowered code. `indexed.small_sound` and
`materialized` decode a copied flag or mask written directly to
the AArch64 result register.
The owner has exclusive access during these loads and stores.

`counts.checked` checks the entry comparison, both destinations and
the returned sum. `counts.crossed` follows the pure path to the comparison
and back to the loop, binding edge arguments simultaneously. Only the
true edge can become a suffix count. `counts.monotone` and `counts.suffix`
justify later hits. `counts.subtract` relates successive subtractions
to the sum. The checker verifies the count and the exact sequence of
one-byte reads from the first index to the end.
These proofs assume verified SSA, little-endian words and the semantics
of the scalar LIR operations. They do not prove the entire emitter.

### Private bit arrays

`packed.privateArray` checks every use and outgoing edge against the
original length. The binding reads the allocation argument independently
in LIR. A single byte access requires the original length. For packed
storage, `size`, `word` and `window` bound aligned and unaligned accesses.
The reservation covers at most 2³³ bytes, hence at most 2³⁶ elements.
`padding` and `search` use zero initialization and the first set bit
of the masked complement. `formed`, `window_bit` and `coverage` establish
the first unvisited index and the selected columns of each full window.
`dense` and `guarded` justify the unsigned range check and the
loop-invariant last full window. `inclusive` reconstructs a length
from a checked successor, even for the empty array. `suffix` and
`prefixMask` cover every visited word and the masked first word.
`population` checks the word sum against the population of a bit vector.
`agrees` checks actual scalar executions against an elementwise model,
including the payload, access bounds, padding, first hit and suffix sum.
These traces sample compositions of the local rules.

`updates.checked` decodes the final AArch64 indexed load and store around
AND or OR, and the x64 memory instruction with or without a scaled index.
It compares their effects at arbitrary argument values and initial memory
against the unfused address calculation. `clear`, `unique` and `shifted`
check BIC and the register form of BTS with an optional negation.
`armShifted` reads the initial literal and the shift directly from the
AArch64 words and rules out overwriting the shift input. A redundant
constant load on x64 or a clobbered shift distance on AArch64 fails.
Argument positions come from the input function. The decoders assume the platform
ABI, reserved scratch registers and exclusive access to ordinary memory.
They cover these complete leaf encodings. They do not infer liveness in
other functions or establish atomicity for concurrent updates.

`population.eightBytes` checks the sum of eight byte counts, including
truncation to the low byte. `arm_ok` binds the four instructions using
the reserved vector register. `amd_ok` executes the scalar masks and
shifts from the word register containing the chosen argument. `spill_ok`
checks the alternate register assignment and both moves through XMM15.
The spill check starts after loading the input and ends before saving
the result. The proofs assume the integer and vector instruction
semantics of the selected targets.

## Native call groups and ranges

[The MIR binding](../tool/formal_parallel.dart) supplies optimized
countdowns with a tail call or an accumulator loop, a scalar leaf and
callers with shared and distinct arguments. For a conditional tail call,
`tails.sound` uses the MIR semantics to check the transfer through a block
that only returns its parameter. `scalars.certified` orders edges
by stack allowance, unsigned counter and remaining forward blocks.
The guard excludes zero on every repeat, even for wrapping subtraction.
The checker rejects self calls in bodies with frame storage. It uses the
frame bound from lowering and assumes the ABI honors accepted tail
transfers. `scalars.owned` checks that every read or write names a frame
allocation in that activation and uses a slot below its width. The
binding supplies the declared widths of cells, instances and records.
It relies on the front end and lowering for the field layout.

`parallel.split_sound` proves that deferring a result user preserves
evaluation when it commutes with each definition it crosses.
The [group checker](lean/dartc/optimize/parallel.lean) applies this twice,
first to the argument producers, then to the calls. It checks the encoded
job table, cost tests, private slots, worker addresses and result reads.
For a range, it follows the entry argument to the tested and decremented
counter. A dynamic cost test must read that same argument.
`parallel.accepted_group` proves that evaluating each call on that snapshot
delivers the same values to the continuation as serial execution. It assumes
deterministic scalar operations on their operands and relies on MIR verification
for value representation and dominance. The runtime interpreter and native
tests exercise serial recovery from a failed thread start.

[Counted sums](lean/dartc/optimize/reductions.lean) check the two versions
of a canonical accumulator loop. Each slice starts at the comparison, then
falls through to it after computing a term. A term can be any pure function
of the index for fixed values of the invariant arguments. The translation
binding checks the argument slots and exercises addition,
subtraction, multiplication and a call into the verified scalar graph,
with signed tests in both directions and a test for equality to zero.
A tail-recursive sum can take its initial accumulator in either argument
position. The two-capture case multiplies by a factor and adds a bias.
The caller adds the seed exactly once, after combining the ranges.

`reductions.sound` and `reductions.seeded_sound` check MIR shapes and
prove a fold identity for natural-number bounds. They assume that both
MIR bodies evaluate the same term function with the same captures.
They do not derive that fact from MIR execution. Only positive counts
split. An unsplit call retains its original high limit and uses zero as
the lower bound. Negative counts, including wraparound with an equality
guard, lie outside the fold identity.

[`differences.sound`](lean/dartc/optimize/differences.lean) checks the
countdown, the calling expression and the caller on both sides of inlining.
The checker evaluates straight-line MIR symbolically. Each opaque effect
gets the same arbitrary result at the same position in the two traces.
The proof preserves all effect identities, operand values and the returned
word. It relies on the counted loop's fold interpretation above, MIR typing,
and the binding distinguishing effect payloads, including reference stores.
An AND mask limits an unknown word. Addition must stay in the nonnegative
signed half, and the larger bound must be strictly positive. The binding
mutates both sides to the same invalid input, changes the step, seed,
operand order or result, and removes or reclassifies a reference store.

[Scheduling](lean/dartc/runtime/ranges.lean) proves coverage by descending
intervals and equality of the partial sums under any completion order in
64-bit arithmetic. A split transfer visits each destination byte once and
cannot overlap the source. A single range relies on libc's `memmove`.
The proof assumes valid byte ranges held live by the owner.

[The runtime binding](../tool/formal_threads.dart) interprets the emitted
LIR with cooperative threads. It also checks the stack bound of each
service against its direct calls and the maximum adapter frame at indirect
calls. For a managed owner, the [heap binding](../tool/formal_heap.dart)
checks the maximum of two paths. One calls a heap service. The other
dispatches and runs a scalar job on the owner. Lean proves the bound covers
every job and rejects a one-byte reduction. The model assumes
`integerFrameBound` for a single frame and excludes system library frames.
The interpreter checks actual intervals, addresses, sizes
and both published permits and observed claimants. It exercises isolated
C calls, a process pool across changes in demand and load, slow and failed
starts, initialization failures and abort on a failed join. A created
worker's storage can be freed only after a successful join. The interpreter
yields between work and publication and blocks on condition waits and joins.
TLC explores alternative claim and completion orders for small batches of
the observed sizes. A failed join ends in abort and gives no credit for
a successful join. The model treats mutex sections as atomic and assumes POSIX
notification and join semantics. Neither model proves OS progress, the
accuracy of a load estimate or a speedup. The [native tests](../test/parallel_test.dart)
and [measurements](../bench/parallel.dart) exercise the target ABIs, real
threads and whole-program costs.

## Signed division in mixed calls

The mixed caller computes indices and sizes from a changing signed word.
For a positive divisor `d`, the checker requires a multiplier `m` whose
product with the divisor exceeds the scale `s = 2^(64+k)` by a bounded amount.
The inequalities are
`0 < m*d - s` and `(m*d - s) * 2^63 ≤ s`.
The interval is strict on the positive side. On the negative side the
sign adjustment allows equality at the largest magnitude. The proof covers
the signed high product, its correction, arithmetic shift and remainder.
Splitting the initial scale into 32-bit limbs establishes the division
invariant. Each doubling preserves it and the search stops by `floor(log2 d)`.

The check reads the actual instruction sequences, including immediate
loads. On AArch64, MSUB produces the signed remainder. The shifted AND
selects the original divisor exactly for a negative remainder. Adding it
gives the Euclidean result required by [num.%](../src/sdk/std/lib/core/num.dart#L126-L152).
The mask must survive MSUB and ASR, and AND must overwrite the shift result.

On x86-64 a positive divisor cannot equal the all-ones overflow operand.
MOVABS can start at CQO or at the adjacent overflow check. The high
product overwrites RDX. When the full product also needs a shift, the
eight bytes of that check and CQO can instead hold TEST RAX,−2³⁰ and JZ.
The sign-extended mask selects exactly the nonnegative 30-bit inputs.
At scale `s = 2^(30 + bitLength(d))`, the multiplier `⌊s/d⌋ + 1`
fits the positive immediate and its product with any such input fits
in one signed word. `guarded_sound` checks the emitted guard, both
destinations and both paths. Other inputs take CQO and IDIV by the
same positive divisor. Neither path must preserve arithmetic flags.

The checker assumes the ISA semantics of [TEST](https://www.felixcloutier.com/x86/test),
[IMUL](https://www.felixcloutier.com/x86/imul) and
[IDIV](https://www.felixcloutier.com/x86/idiv), including modular
multiplication for the low word. It checks representative register
assignments. The assembler must see every incoming edge at a bound
label and retain both inputs until use.

## Frame exits

`native_returns.bounds` and `different` separate saved words below the
frame record. `probes` partitions local storage into adjustments of at most
one page. `verified` checks the entry and exit sequences against the same
layout and both branches against the return address. `backward` proves
the relative displacements reach that sequence. On System V AMD64 one
word of local storage or alignment can be pushed below the saves.
`singleWord` separates its address from all saves. Discarding it into
[R11](https://gitlab.com/x86-psABIs/x86-64-ABI/-/blob/master/x86-64-ABI/low-level-sys-info.tex)
leaves the result and tail arguments intact. The checker rejects a
different push, a pop into RAX and a spurious save in the map.
[The binding](../tool/formal_returns.dart)
emits three returns after a call with one to four integer arguments still
live. It checks the x64 register pushes and short and near jumps, large
AArch64 frames with both paired and single accesses, and both sides of a
page boundary. It assumes the native instruction semantics and a callee
that obeys its ABI. It makes no claim about unrelated function bodies.

## Native instruction encoding

`indexed.sameBlocks` proves that layout preserves the entry and every
block exactly once. The binding checks membership by block identity.
The placement pass scans a finite list once. Each chosen group claims
disjoint blocks and replaces its members at one of their positions.
For a conditional latch, it keeps an optional operation adjacent to
the test so that either path needs only one taken branch.
Both instruction selectors use this order. The check exercises a
conditional back edge falling through to its test in the argument
loop and rejects a missing block or a different entry.

`logical_sound` decodes the size, rotation and repeated run of ones in an
A64 AND, ORR or EOR immediate. The accepted instruction applies the requested
operation for every input word. `logical_swapped` covers a constant on
the left. The binding checks both the assembler and the instruction chosen
for a function taking an argument.

`unsignedCmp.sound` decodes both complete leaf bodies and checks their
operands against the source ABI argument positions. It covers immediates
on either side, negative one, x64 TEST against zero and conditional
branches over the first return. The checker assumes ordinary ABI entry
and return and models the integer result. It does not cover arbitrary
surrounding code or spills.

`series.sound` decodes complete A64 and x64 leaves for adjacent literal
stores. It compares every field and value with the scalar LIR, including
wrapping and descending sequences. `lanes` proves that the two lanes,
advanced by twice the difference, produce the same ordered writes.
`countdown` justifies the four-pair loop's decreasing counter.
The operands are valid fields in a single owner-local object. These
leaves have no floating-point arguments, spills or intervening calls.
Shifting both generated loops by a word must fail the check.

`series.clear.sound` separately checks the System V x64 zero initializer.
It decodes the argument copy, PXOR, every MOVUPS, the optional final
MOVSD and RET. Expanding the lanes to individual words must reproduce
the exact LIR sequence, including its signed displacements. The union
of bytes written agrees for every base address. The proof assumes valid
addresses in unpublished owner-local storage and the reserved XMM15.
Wrong widths, registers, offsets and return instructions are rejected.

`address_sound` checks the REX, ModR/M, SIB and
signed displacement of a 64-bit x86-64 LEA for every register state. It covers
base-relative operands. Symbol references are left to the linker.

`branch_sound` checks the destination of a taken local branch, relative to
the current A64 instruction or the end of the x86-64 instruction.
[The binding](../tool/formal_isa.dart) supplies the expected opcode and label
positions from the test program, independently of the assembler's offset map.
It includes jumps that force other jumps to widen, a local call and a relocated
external call. The proof covers target correctness. It assumes valid register
numbers and labels bound on instruction boundaries, and leaves layout
minimality open.

## Local objects and native obligations

[Call destinations](lean/dartc/lowering/destinations.lean) reconstructs
space requirements from the MIR of the existing repeated property operation.
The read service asks for no bytes and the write service for one possible
three-field link. These widths precede all Dart calls in the certificate.
Lean checks the order, ownership, forward transfers at storage sites,
original operands, result identities, actual addresses and return values.
A prefix sum bounds each interval independently of the compiler's plan.
Nested calls receive their own subintervals. The native binding includes
the enclosing stack adjustment, first object, outgoing addresses, moves,
direct call and return on AArch64 and System V x64. Moving the destination
one word, overlapping slots, changing the base, publishing a reference
from an entry or dropping a reservation fails the check.

This check assumes typed MIR, verified control flow and the platform's
ordinary stack discipline. It covers a closed graph of fixed instances
and direct calls. Independent rejection probes cover escaping or repeated
calls. The [lifetime checker](lean/dartc/runtime/lifetime.lean) checks both
versions of the property and detach services. The private version must
neither allocate a managed link nor record a barrier or deliver an event.
The managed trace still requires the remembered edges and queued events.

[The scope checker](lean/dartc/optimize/scopes.lean) decodes the original
entry. It checks a fresh target, a scalar constructor, no use of an
erased record, the owner of each callback, all six field offsets and
reference flags, adjacent accounting and the unique lexical exit.
The frontend's receiver types, SSA dominance and root classification
remain obligations of their own passes. Each activation has a distinct
target. The checker rejects transfers back into the entry. Its projection
leaves every other effect and transfer in place. A reverse traversal
determines exactly which callbacks to append. Induction on the requests
equates that list with a forward registry processing detach by identity.
The callback lemma permits arbitrary state changes and shows that
successive deliveries preserve both the operands and the return value.
The public scope guarantee supplies liveness through the lexical use.
This proof makes no assumption about a particular collection time.
Unspecialized calls and early shutdown retain the shared registry.

[Expansion](lean/dartc/optimize/products.lean) observes each operation
and its inputs in evaluation order, giving the factory a separate
environment. This includes the allocation and constructor. The actual
caller after expansion must match for every possible assignment to
the parameters and intermediate results. The check assumes a typed
straight-line factory and the verifier's use-before-definition rules.
[Local projection](lean/dartc/optimize/localWords.lean) then checks
single-block frame objects and cells at the storage chosen by placement.
Only initialized, in-bounds scalar slots may supply a value. A store
or lexical use cannot itself supply one. Everything outside those slots
remains an ordered operation with its operands, including a native call
whose address becomes a direct symbol. Each observation names its
result independently, so ignoring an unused foreign result cannot erase
the call. The verifier checks dominance and the target writer owns the ABI.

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

## Reading fields across a tag test

The same [binding](../tool/formal_leaf.dart) gives the [reader
checker](lean/dartc/optimize/reader.lean) a two-way dispatch on a single
receiver. `reader.accepts_sound` compares the two fields and the operation
for every possible tag. `reader.lowers_sound` decodes the corresponding
word operations and proves both load addresses for every base and tag.
The unselected offset can be outside the object. These claims assume
verified SSA, a zero-extended tag and valid fields for the selected class.
They cover scalar addition, subtraction and multiplication. Swapping
the choices or corrupting the displacement fails the check.

When the input type admits exactly two tags, the binding also checks
that both survive inlining. `projects_sound` checks the resulting address
for each admitted tag and every object base. It relies on the frontend's
receiver type, including all possible classes at a mixed entry. The
separate `selects_sound` theorem checks the scaled subtraction for arbitrary
64-bit operands from each ABI. It decodes the shift count or sign-extended
immediate and checks the input registers, result register and return.
The binding checks the tag permutation for interleaved sibling groups.
`tags_sound` shows that each declaration appears once and that unrelated
classes retain their slots. For an adjacent AArch64 load, `armLoad_sound`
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

## Object layouts

For each emitted class tag the checker reads the size and reference offsets
from the actual little-endian table. It checks them against the field indices
and the offsets used by lowering. Every accepted visit starts after the header
and fits inside the allocation. Overwriting a dirty first word must clear
both age and color while keeping the tag. A mark preserves the tag. This
assumes that the front end identifies the reference
fields correctly and that the allocator reserves the requested bytes. The
extended checks cover inline strides, weak targets, conditional values and
the callback, token and charge of an attachment. An allocation for a known
length must cover all elements with less than one word of padding. For each native target the
harness decodes the emitted service prologues. It reads direct and tail
calls from the final relocations. The bound computed from LIR must include
the largest callee exactly once. A smaller or larger peak fails even when
the caller has a conservative frame bound. The system ABI and the separate
bound for indirect calls are assumptions at this boundary.

## Linked heap storage

[The image check](../tool/formal_storage.dart) links
[the array caller](../test/collection/storage.dart) through `ObjectPlan`.
Its only zero-fill section is heap state. Read the writable loader range
and the section separately. The size with span reuse follows from the
number of cursors, bitmap rows and buckets in `runs.indexedBytes`.
The same expression bounds the collector's actual clearing range in
`runs.clears`. With collection before every allocation the last word
in this program is the allocation budget. A truncated mapping or an
indexed state with only the budget prefix must fail.

In [renew](../test/collection/renew.dart) no reference remains live at
any allocation. With no external or weak roots either, the collector
can reissue storage on the miss edge. `collection.issued_sound` proves
that the object fits and that its end partitions the grant into occupied
and available bytes. The previous cursor cannot be restored. The binding
starts the allocator without a prior mapping. It observes its system
requests, state reads and writes, and the header and bounds after a
growing and then a shrinking request. It derives the bound from the
request sequence and probes both ends through the generated range
test. The last two words of a partial granule must remain accessible.
The unsigned distance in words fits a positive signed range even when
subtraction wraps. The checks include the reservation limit, the next
word and a failed mapping. They assume aligned positive requests and
the target mapping service's contiguous result or error.

## Frame index

`frame_index.lookup` proves lookup by induction over ordered sites within
one slice. The previous plan offset starts at zero. The prefix holds
the high digits of the XOR between this offset and the next one.
Reading digits preserves the PC. The terminal contributes the low
two bits on ARM64 and none on x64. A skip preserves the plan and
advances by 31 or 127 units respectively without matching a site.
The final byte accounts for the rest of the distance, even when
it is zero. Each step consumes one byte.
The proof assumes aligned return PCs and table offsets that fit in 32 bits.

[The binding](../tool/formal_collection.dart) uses the known widths of
frame slots to place plans on both sides of the 128 and 16,384 boundaries.
It checks directory entries, repeated starts for empty slices, encoded keys
and observed addresses against those sites for both instruction units.

`frame_code.maskStep` proves progress and enumeration order for every
nonempty set of up to nine bits. `frame_code.checked` checks the actual
plan bytes against slot, register and save operations, then the addresses
the collector reads across three frames. [The binding](../tool/formal_descriptors.dart)
exercises both the full reader and the subset selected by live uses.
It swaps two bits, moves saves, changes a bank count and truncates a
plan. The inputs here describe frames directly. The following check
derives locations independently from emitted machine code.


## Root and collection traces

[The collection checker](lean/dartc/runtime/collection.lean) proves by
induction on reachability that an accepted observation includes every root
and preserves every word of every reachable object. The graph and incoming
values are fixed before executing the services. The caller loads a sequence
of reference fields in MIR. Only the scope of a finalizable variable needs
the first field. The return expression reads the others after the call.
[The machine-code reader](../tool/formal_stack.dart) walks uses backward
after optimization and lowering. Lean checks those inputs against the full
sequence and requires a distinct read location for each, even if dropping
a scope use made the map and lowered program agree on a shorter list.
The reader decodes the emitted prologue, spills and register
moves of the caller and the saves of the collecting callee. The call
opcodes, relocations, argument setup and ABI-preserved registers determine
which memory addresses the stack walk must read. The caller carries a
scalar through the same call. The decoder handles the instructions on
these fixture paths and fails on an unknown encoding. The fixture places
the text anchor after a 1024-byte prefix. It adds that known length to
each streamed PC and matches it to the return address in the assembled
code. A direct call to a leaf must leave no map.

A result that is never read needs no location. Calls, stores and
explicit lifetime uses still consume operands even when they have no
reader. For ordinary word definitions [the checker](../tool/formal_collection.dart)
gets the reads and effects from a caller and the selected definitions
from `RegisterAllocation`. `collection.needed_sound` proves that it keeps
exactly the reads and required actions in their original order. Changing
only discarded words preserves the entire sequence of operand values.
This assumes a verified body and effect-free ordinary operations on
valid inputs. Constants and comparisons deferred to their users are
outside this lemma. The stack test also puts a discarded field read
after a collecting call. The earlier argument must not survive for that
read, while an explicit lifetime still keeps a field alive.

The checker projects the spills in the middle frame from the locations
derived from instructions. It requires exactly those FP distances in
increasing order. Changing the first or last distance separately tests the
address check. Reversing the list alone tests the order used by slot masks.

The harness takes the final call PCs from the assembled section on each
target. It drops a leaf return, encodes the two frames with `FrameTable`
and executes the allocator, reader, barrier and collector LIR over sparse
memory. Lean checks the read locations and the two save banks against the
independent decode. Omitting a root, moving a spill by 1,024 bytes or
changing a save location must fail without changing the instructions.
Another control removes the scope use before optimization and re-emits
the code and maps. Native ownership tests check the source-to-MIR step.
Object checks include a cycle, an inline tail, a scalar lookalike and an
old owner. Both the direct barrier and a lowered store remember the old
owner just once across two writes. The binding locates the age byte from
the original allocation and checks the collector's writes, the two barrier
reads and the resulting age independently. Omitting the barrier loses
the child.

[Free-run tests](../tool/formal_spans.dart) know the holes from the
allocations and which objects remain rooted. They observe the first bin
address and skipped sizes. The mask is reconstructed from those
holes. The highest remaining bit selects the first eligible class. The
largest class and the next search position fit in the 64-bit word.
The checker rejects a wrong head offset and a changed occupancy bit.
Monotonicity excludes an earlier size class from a successful search.
The observed skips cover each distinct shorter size in the requested
class once. For an aligned request, each has space for the third word
that links to the last run of its size.
Each step consumes a group or advances a bounded size index. The tests
drain the resulting grants, including reinserted tails, without collecting.
The checker proves disjointness from live storage and coverage of every
original free byte for those runs. Lowered region exits exercise both an
unchanged grant and a refill without collection. For consecutive regions
the checker compares the saved pair with the first release and the state
on arrival at the next allocation. The binding counts loads across an
intervening scalar call, a collecting call and an indirect call. The
classification of effects is assumed here. Stress lowering cannot rewind
over the allocations.

The [sweep binding](../tool/formal_runs.dart) observes the loads made by
the runtime LIR. Live objects delimit the first gap. The scanner must
read each word up to the next live line or the sentinel exactly once.
For a nonzero shifted complement the first free bit remains in the
current word. Shifting past the occupied prefix therefore preserves the
rest of the word without wrapping the shift count.
The two partial words at the ends of a line-aligned gap can hold at
most 4,032 bytes. A 4,096-byte request goes to the upper range while
a later 4,032-byte request still finds the gap. Draining whole grants
must return every gap once, including isolated lines and runs spanning
word boundaries. The checker rejects omissions, repeated grants and
stalled cursors. A permutation preserves the original free bytes and
disjointness from every live object.
[The checker](lean/dartc/runtime/runs.lean) reconstructs each bit
from the live intervals, including the compact encoding. The collector
traces two adjacent headers independently even when the two share a bit.
A 16-byte suffix can satisfy a minimum request in the same sweep. It checks the
prefix before a marked granule, the order of grants, the transfer of a
remaining group and the growth of the allocation allowance. It compares
successive traces below, within and above the two-interval ceiling.
The proof shows that two equal observations reach that ceiling whenever
at least 32 KiB survives. The binding includes both bends of the curve.
Before exhaustion both ends must keep their colors on a young pass and
switch with the heap on the next full pass. Leaving one header or the
whole heap unchanged fails. The bounds on the prior allowance and the reservation keep
the sum within a signed word. With the same roots it checks
that short and long grants reduce the next full trace threshold or cause
a full trace and reset it from survivors. Each sweep step reduces the sum
of the remaining cursor distances. Growth at either end leaves a disjoint
gap. The last partial chunk can be used, and exhaustion after a young
trace must first repeat the trace with old roots.

For every fixed width, two colliding tags exercise a group miss and hit.
The checker compares the addresses read by the allocator with a row and
column calculated from the public allocation request. It decodes the native
entry through the two slot loads and rejects a changed mask, row or load
offset. `runs.group_sound` proves the decoded mask selects the remainder
for every tag. This assumes the ABI tag register and isolate base, and
the usual address arithmetic on mapped slots. Slots cannot alias across
widths. Consuming one object preserves a whole number of strides, so a
miss cannot discard a suffix. A general refill takes all remaining
bytes without charging them twice. The binding also records each `memset`
argument. The checked ranges follow from the pre-collection heap bounds
and mark origin. The interpreter assumes the C byte-fill contract.

[Lifetime tests](../tool/formal_lifetime.dart) run the property search
with distinct addresses and a known chain. Lean checks every key and
successor load as well as the returned slot. For a non-null key and
finite, acyclic chain, `search_sound` proves that an existing identity
wins over every hole. Otherwise a hole is used if one exists. Only a
fresh allocation is prepended and its successor is never overwritten.
The proof assumes that a cleared key has a cleared value. The collector
checks cover this separately.

The tracing cases perturb the order of fields
and reach a conditional key through another key. A justification order
proves that nothing in the observed closure depends on itself alone.
Closure under enabled edges proves completeness. The checks distinguish
registrations with a shared token, compare actual foreign calls as a
multiset, and check charge balance and the guard during the callback.
They assume the interpreter's word, page and call semantics. The native
tests cover the C ABI and observable callback behavior. They allow zero
Dart deliveries and leave collection timing open.

The closed dispatch check starts with a known chain. A collection
makes each registration pending. The checker runs the emitted removal
and event loop, reads the retained and cleared fields, inspects the
remembered owners and records indirect calls including their tokens.
`detach_sound` checks one visit per entry, preservation of all nonmatches
and cancellation of every match. The dispatcher consumes its own pending
queue exactly once, including distinct entries sharing the same token.

A charged native registration in the [lease program](../test/collection/leases.dart)
is observed both before and after MIR optimization. `charges_sound`
pairs each published charge with its immediate accounting operation.
Neither service can collect or invoke a callback. `prefix_safe`,
`append_safe`, `clear_safe` and `skip_safe` justify starting a non-null
key search after a prefix of null keys. `exchange` proves that moving
a displaced keyed survivor to the tail preserves all obligations.
`moves_safe` bounds the writes made by a partition. The count fits in 32 bits. `cancel_sound`
checks the observed vector loads and writes, survivor identities, charge
and absence of foreign calls. The trace changes owners, appends after
a detach, collects an object in the skipped region and closes twice.
The release guard and the count occupy disjoint four-byte fields.
These checks assume a single mutator and the documented prohibition on
a native finalizer reentering Dart.

## Allocation calls

[Allocation sites](../tool/formal_allocation.dart) assemble a caller and
its reachable services on all three targets. They describe the source
fields through the driver and read the resulting object constants. The
layout checker compares the table to the declared field positions and
inline stride. Moving one strong offset by one word fails even when the
field count is unchanged. The instruction checker reads each
relocation, the instructions that supply the tag and optional second
word, and the root at the relocated return PC. A branch spanning the
sites forces displacement growth on x64. The fixed entries encode a
width in bytes or a count of references. Other calls pass the width or
length in X1 or ESI. A label prevents removal of a preceding move.
Negative cases change the target, call, return PC and root separately.

The proof derives the size of the requested storage from the field
count. For arrays, removing a move requires that the register supply
the same length on every incoming path. It assumes the target ABI and
the linker's resolution of each call relocation. The collector traces
below check the allocator separately.

## Heap instructions

The [instruction checker](lean/dartc/isa/heap.lean) reads the complete leaf
from each selector. It checks the ABI input register, the AArch64 CLZ
with or without RBIT, and x64 BSF or BSR with their conditional move
and the BSR inversion for all 64 possible bit indices and the zero
case. Both x64 scans set ZF on zero and leave the result unspecified.
The checker also decodes direct x64 stores through the returned address
and checks displacement, width and all written bits including sign extension.
The binding changes a register, the zero result, flags, mask, width,
displacement and constant in negative controls.

For x64 shifts the binding passes the result to one of four word
arguments in a tail call. The checker follows register moves and SHL
through the emitted bytes up to the jump. The result must use the
low six bits of the original count, and each other argument must keep
its input value. R10 and R11 are scratch registers. The binding checks
the jump relocation and rejects clobbering a live argument even when
the shifted result is correct. The proof assumes the System V register
assignment and a linker that resolves the recorded tail jump.

For a heap at offset zero, the ABI keeps the isolate base in x28 on both
AArch64 hosts and R15 on x64. The binding checks that loads from these
registers use the cursor, limit, grant number and grant base offsets. It also
decodes AArch64 LDP followed by subtraction in both load orders, including
a pair whose second load replaces the base. The proof assumes the isolate
register is reserved on entry and that both words are readable.

The initialized allocation service clears the first payload word, then
works backwards in pairs. On both ARM64 targets the binding checks the
actual store pair, result and cursor registers, stride, stop and both
branch destinations. For a word-aligned payload of at least one word,
`clear_step` and `clear_done` prove that each iteration decreases the
remaining extent, never touches the tag and leaves no uncovered byte.
The two stores may both clear the first word.

For a null check with a constant default, a common successor lets the
non-null arm run straight through. A default jump has neither a reference
load nor a branch, so it cannot participate in the scheduling of reference
walks. `schedule_sound` proves the stable partition preserves all labelled
blocks. `nullable_sound` additionally checks the emitted conditional loads
on both ISAs, including which addresses the caller observes and whether
the second field is read. This instruction check covers word loads with
small displacements and negative immediate defaults. It assumes readable
fields on the traversed path.

Arena membership compares the word offsets of a candidate and the limit.
Rotating a byte distance by three sends any nonzero low bits above every
aligned offset. An unsigned comparison excludes those values. The proof
decodes both the grant limit and the arena end on each target, assuming
word-aligned bounds. The two-part arena is at most 8 GiB. The same
comparison works for grants ending inside a mark granule. The bitmap
still uses one bit per 32 bytes.
The root maps and class plans determine which words to examine.

## Construction in batches

[The chain checker](lean/dartc/optimize/chains.lean) relates the recursive
constructor to a sequence of grants of arbitrary lengths. It checks the
source and rewritten MIR, the grants, the result and all object words
written by the lowered LIR. Its model assumes consecutive free storage
and a finite nonnegative count. Removing a link must fail. The native
tests also cross a refill boundary and collect between grants.

[Call inputs](lean/dartc/lowering/inputs.lean) reconstructs the sources of
each parameter from the functions, their call arguments and every transfer.
Under the verified MIR arities, an arrival follows a finite chain of these
bindings. Entry arguments, indirect calls and nonliteral operations can
supply arbitrary words. Induction on arrivals covers cycles without assuming
how often a loop runs. A fixed count requires agreement at every source.
For a range, the bound on the largest count establishes that multiplying
by the node width fits a word. The [binding](../tool/formal_inputs.dart)
executes the lowered builders and checks allocation sizes. The same 2,049
padded nodes take one reservation with known callers and two with an
external entry. A longer chain just beyond the window still takes multiple
grants despite a known count. At each refill, the checker follows the
actual return jump at the call relocation to the fill loop.
The check decodes the moves of the allocation result and preserved
reference, and the store at the link offset. It rejects changing the
root register without changing the count. Instruction boundaries, the
target ABI and the fixed meanings of the decoded instructions are assumed.

For complete trees, [oneOwner](lean/dartc/lowering/layers.lean)
compares the external clients found in MIR with the arity and each
destination argument count after lowering. Making the builder a root,
taking a reference to it or adding another client forces the ordinary
signature. The separate region and layout checks above and below
establish which values can share storage and how much they need.

[Tail calls](lean/dartc/optimize/walks.lean) use the MIR execution
relation for a terminating run. Under locality of primitive operations,
the new entry initializes the same arguments and each back edge simulates
a self call whose result was immediately returned. The [binding](../tool/formal_chains.dart)
checks both graphs for a traversal and an owner held through a resource
operation. Swapping arguments, changing the target or dropping the
operation must fail. A traversal borrowing frame storage keeps its call.

When following references, the next address can be calculated from the
previous one only if it equals the link just read. The guard checker reads
the step, comparison, branch and cold block. It checks that lowering adds
only arithmetic and a comparison before branching and proves equality of the
loop arguments on both paths for any values of the two addresses. Changing
an accumulator or following a prediction after a mismatch must fail.

### Level construction and traversal

[The layer checker](lean/dartc/lowering/layers.lean) gives each node a
different whole-object slot. For all arities at least two and all finite
nonnegative ranks, the child intervals exactly partition every slot
except the root. Each interval precedes its parent. The queue shortens
by the arity minus one until the cursors meet. After `j` edges the first
node of the level is exactly the total node count minus the number of
nodes down to that level. Its first field points to the next such node,
or holds zero exactly at depth `d`. The accumulator starts with the leaf
value. Each edge combines as many copies as the arity and adds the parent
term. The proof equates this recurrence with the sum over all nodes in
64-bit arithmetic, including overflow.

[The binding](../tool/formal_layers.dart) passes the constructor MIR from
both sides of terminal expansion to an object interpreter. It evaluates
the two paths through the reader symbolically, including the order and
multiplicity of the child terms. Lean compares the resulting prediction
with every store, reference read, slot, result and returned address from
the lowered code on dirty storage. For each caller Lean reads the actual
LIR test, transfers, increment, allocation, destination argument and uses.
A proposed protected region has to be closed under every incoming edge
except the passing test. An induction on arrivals bounds the rank and
proves that a temporary cannot reach the retained range or overrun the
allocation. Negative cases skip or repeat the terminal read, move the
encoded offset and its claim together, reuse the wrong address, introduce
a collection or change a guard.

This relies on verified SSA, the closed direct-call graph, accurate call
effects, the allocator's contiguous grant and the existing word-operation
semantics. The interpreter checks the actual finite images. The general
index and sum theorems do not depend on the tested depths.
