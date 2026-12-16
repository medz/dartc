# dartc architecture

dartc is an independent ahead-of-time compiler written in Dart. It compiles Dart
programs to native executables, object files, static libraries and shared libraries.

The diagram includes planned packages. Today [the driver](pub/dartc_driver/lib/src/codegen.dart)
calls the ISA backends directly. [Target](pub/dartc/lib/src/api/target.dart)
belongs to the public compiler API. Introduce a new package only when a
real caller needs its responsibilities. [Implementation roadmap](https://github.com/medz/dartc/issues/244)

```text
dartc CLI / public API
  ▼
dartc_driver                            select output and target
  ▼
dartc_frontend                          resolve libraries in their analyzer session
  │  analyzer AST → SSA MIR per function (dartc_ir/mir.dart)
  ▼
dartc_optimize                          optional MIR pass over one library and its parts
  │  fix declaration summaries before optimizing the reachable bodies
  │  when this pass is off, functions are ready as soon as they resolve
  ▼
per-function compilation                preserve stable declaration order
  │  dartc_optimize                     per-function SSA MIR → SSA MIR (optional)
  │  dartc_lowering                     SSA MIR → SSA LIR (dartc_ir/lir.dart)
  │                                     record any dartc_runtime helper references
  │  code generation                    emit one function for the selected target
  │    ├─ native LIR                    optional loop or SLP vectorization (planned)
  │    │  dartc_aarch64 / dartc_x86_64   select and encode via dartc_isa
  │    └─ dartc_wasm                    structured WebAssembly body (planned)
  │  return function and data fragments with symbolic references
  ▼
dartc_driver                            assemble results in stable order
  ├─ dartc_object                       native sections, symbols and relocations
  │    ├─ encode objects or archive them → object file / static library
  │    └─ in-memory objects → dartc_linker + platform → executable / shared library
  ├─ dartc_wasm                         WebAssembly bodies → module (planned)
  └─ dartc_ffi                          export signatures → C header, when requested
```

Start with a Dart program and what its caller can observe. For language semantics,
use `specification/dartLangSpec.tex` and the feature specifications in `accepted/`
that apply to Dart 3.14. For library calls, use the public API contract. For
native calls, use the applicable C header and target ABI. SDK output and notes
about its VM or AOT compiler describe that implementation. [Pinned language sources](third_party/language)

## Repository layout

The root is an unpublished Pub workspace. Its `pubspec.yaml` lists the
members, and each package declares its own dependencies. In this layout,
`pub/dartc/` owns the `dartc` command and the public `package:dartc/` imports. [Public package handoff](https://github.com/medz/dartc/issues/277)

| Directory | Responsibility |
| --- | --- |
| `pub/dartc/` | Published CLI, compiler API, interop declarations and bundled compiler libraries. |
| `pub/dartc_*/` | Internal Dart packages developed for dartc. Their boundaries follow the compilation features and public interfaces they provide. |
| `src/` | The existing compiler and its remaining callers. Delete code here as the independent packages take over. |
| `src/sdk/std/` | Pinned upstream library declarations and sources. Their final location is `std/` after #274. |
| `third_party/` | Third-party checkouts. The `language/` submodule pins the Dart language specification and adopted feature specifications; `co19/` pins the official conformance suite. |
| `tool/` | Workspace commands: building dartc with itself, packaging releases and generating library data. |
| `fuzz/` | A workspace package that compares generated programs built by dartc with the official `dart`. |
| `formal/` | Lean proofs of algorithms. `tool/formal.dart` has Lean check what the code produces. |
| `patches/` | Patches to Pub dependencies in Patchwork's format, including the analyzer patch. |
| `bench/` | A workspace package that compares executable size, peak RSS and run time for fixed applications and small programs built by dartc and the Dart SDK. |
| `test/` | co19 through `pub/`, programs that record decisions and regressions, and tests of the command and C callers. |

Throughout the refactor, the upstream standard-library copy stays at
`src/sdk/std/`. Once the compiler refactor is complete, move that copy to
`std/` with its upstream license and revision. A command to refresh the copy
belongs in `tool/`. Packages that implement library operations own any
dartc-specific code those operations need. [Current SDK sources](src/sdk/README.md)

## Compilation pipeline

The front end constructs dartc's first executable representation directly from
the resolved AST. Both the mid-level IR (MIR) and low-level IR (LIR) are in
static single assignment (SSA) form. MIR expresses operations on Dart values.
LIR makes their machine representations, control flow and calls explicit.

| Package | Responsibility |
| --- | --- |
| `dartc` | Provides the CLI, public compiler API and interop declarations. The CLI and API submit compilation requests to `dartc_driver`. |
| `dartc_driver` | Selects the target and output kind, schedules compilation from the program's entry points and passes the ordered fragments to the selected writer or linker. |
| `dartc_frontend` | Uses analyzer to parse and resolve source. It visits the resolved AST in the owning isolate and emits declarations and function MIR with stable references and source locations. |
| `dartc_ir` | Owns the two SSA models. `mir.dart` defines Dart operations, effects, values and block parameters. `lir.dart` defines low-level operations and their value types. |
| `dartc_optimize` | Rewrites SSA MIR at two scopes. A library pass can use visible callee bodies across functions. Local passes optimize a single function. Both are optional and preserve observable results, effects and exceptions. |
| `dartc_lowering` | Translates MIR into LIR on every build. It chooses value representations for the target and makes required checks, memory accesses, calls and runtime dependencies explicit. |
| `dartc_codegen` (planned) | Share per-function code generation when native vectorization or another target needs it. The driver currently sends LIR to `dartc_aarch64` or `dartc_x86_64`. |

The optimizer imports `package:dartc_ir/mir.dart`. Instruction selection imports
`package:dartc_ir/lir.dart`. Lowering imports both and consults the target.
The two libraries share declaration identifiers and source locations, so a call
can refer to the same function on either side of lowering. Each level has its
own instructions and SSA value types.

### Target, runtime and artifact packages

| Package | Responsibility |
| --- | --- |
| `dartc_target` (planned) | Share layout, enabled features and calling conventions when the existing target and ABI interfaces need a common description. |
| `dartc_isa` | Defines the interface that native backends implement for instruction selection and encoding. It describes register classes and aliases, operand constraints, and the registers an instruction reads or writes, including implicit operands. |
| `dartc_assets` | Decides where executables find the code assets they reference: reads `--asset` supplies, checks each library against the target, and places it in `lib/` beside the executable for a lookup table that `dart:ffi` consults at run time. |
| `dartc_hooks` | Runs the build hooks of the packages a program reaches, as `package:hooks` defines the protocol: finds them through pub's package config and graph, has dartc compile each hook for this machine, runs them in dependency order with metadata passed on, keeps executables and outputs while their sources, inputs and dependencies stay the same, and gives their code assets to `dartc_assets` as supplies. |
| `dartc_ffi` | Describes the C-facing types, signatures and symbol names of foreign calls and native exports. It writes C headers from those declarations. Native call lowering uses the same signatures with the selected target ABI. |
| `dartc_runtime` | Supplies target-program code and data for operations that need a runtime helper. Each helper identifies its dependencies. |
| `dartc_object` | Collects native fragments into aligned sections, symbols and relocations. It writes relocatable Mach-O, ELF or COFF objects and packages object members into static archives in the format selected by the platform. |
| `dartc_linker` | Links native objects into executables and shared libraries. It resolves symbols, lays out sections and applies relocations using the selected ISA and platform rules. |

### Target implementations

A native target pairs an instruction set architecture (ISA) with a platform.
The driver supplies their implementations to code generation.
On ARM64, macOS and Linux use `dartc_aarch64`. Linux x64 uses
`dartc_x86_64`. [Output selection](pub/dartc_driver/lib/src/output.dart)
chooses Mach-O for macOS and ELF for both Linux targets. The ISA and
platform contracts together determine argument locations, reserved
registers, stack alignment and final image layout.

| Package | Responsibility |
| --- | --- |
| `dartc_aarch64` | Selects AArch64 instructions, describes register constraints and emits machine code with relocation requests. |
| `dartc_x86_64` | Selects x86-64 instructions and addressing modes, describes register constraints and emits machine code with relocation requests. |
| `dartc_macos` | Applies the Darwin ABI, selects Mach-O for objects and writes Mach-O executables and dynamic libraries from the linker's layout. |
| `dartc_linux` | Applies the Linux ABI and selects ELF for objects and final images. Linux ARM64 pairs it with `dartc_aarch64`, and Linux x64 with `dartc_x86_64`. |
| `dartc_windows` | Applies the Windows ABI, selects COFF for objects and writes PE executables and DLLs from the linker's layout. [PE/COFF format](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format) |
| `dartc_wasm` | Translates LIR to structured WebAssembly code, places values in locals or on the operand stack, and writes a module with its imports and exports. [WebAssembly execution and modules](https://webassembly.github.io/spec/core/intro/overview.html) |

Windows and WebAssembly are planned backends. The current release targets are
macOS ARM64, Linux ARM64 and Linux x64. [Supported platforms](README.md#supported-platforms)

## Native acceptance

Start with the complete Dart program or the real caller of a library. Define
what it must observe from the pinned language rules, public declarations and
target ABI. Identify the implementation choices these leave open. Design from
that contract and the capabilities already in `pub/`. A VM patch, a layout
in `src/` or a historical proposal in an issue can explain a cost or a caller
to retire. None defines how SSA must represent a value or implement a service.

Check target selection separately from SSA ownership. The CLI uses
`hostTarget` by default. [The Dart API](pub/dartc/lib/compiler.dart)
sends the target in [CompileOptions](pub/dartc/lib/src/api/options.dart),
which currently defaults to macOS ARM64. For a native API run specify
`target: hostTarget!` and check the output format and architecture. Exercise
omitted options separately for [release qualification](https://github.com/medz/dartc/issues/275).

Deliver a shared capability together on **macOS ARM64, Linux ARM64 and Linux
x64**. A platform-specific contract needs the hosts where it applies, including
both Linux architectures for Linux functionality and both operating systems for
shared AArch64 code. Run a shared control on the other supported hosts. Add a
new target to the same checks when introducing it.

| Claim | Evidence on each host |
| --- | --- |
| Executable | Run the ordinary build with `--report-backend` and the strict build with `--only-ssa --report-backend`. Check `backend=ssa`, the target, output and exit status. |
| Mixed boundary | Name the bodies in `SsaExecutableContract`. Exercise both call directions and make the caller observe the result. Report the remaining owner and reason. Use a separate strict control for the SSA capability. |
| Object or static archive | Require the exported Dart bodies in `SsaObjectContract`. Link and run an independent caller with the generated header. Name any remaining adapter. |
| Shared library | Load it and call its exports. The existing compiler still supplies its bodies. A shared image writer proves no SSA body ownership. |

Cross-generation checks bytes. Emulation checks behavior. A successful fallback,
a skipped fixture or an uncalled symbol cannot establish native SSA execution.
Keep these cases separate in the report. The [command](test/command_test.dart),
[mixed](test/crossing_test.dart) and [library](test/library_test.dart) tests
exercise the distinct contracts.

For **each implementation** that affects native programs, build an equivalent
hand-written C program and a hand-written assembly version of the hot work
inside the same caller. Use AArch64 on each ARM64 host and x86-64 on Linux x64.
Match the observable work, inputs, lifetime, allocation, safety checks and
thread budget. Measure the complete path and the hot part separately. A C
caller that invokes the Dart code only checks interoperation. Disassembly of
compiler output only shows what the compiler emitted.

Require at least the speed of optimized C on each workload and target. Account
for generated text against C and assembly, the final linked bytes, peak RSS
and compiler costs. Include small and large inputs and controls that need the
general path. A regression on one host or workload remains visible even when
others improve. Missing measurements and inconclusive comparisons remain open.
Publish the sources, inputs, commands and per-host results with the change.
[Measurement procedure](.agents/skills/dartc-codegen-performance/SKILL.md)
· [Reference runs](bench/README.md#native-references)

Deliver [native parallelism](https://github.com/medz/dartc/issues/392) with
each capability. Demonstrate actual overlap on eligible work, a required
serial case and the cost including startup and join. Bind new algorithms to
their [proofs](formal/README.md) through the implementation that runs.

## From a Dart function to machine code

In `step`, the resolved AST gives `x` and `y` the Dart type `int`.

```dart
int step(int x, int y) {
  final z = x + y;
  return z < 0 ? y : z;
}
```

As the front end visits the AST, an assignment to an ordinary local defines
an SSA value. Branches pass values to successor blocks as arguments. Here the
parameter of `done` carries the selected value. A loop header can declare its
parameters before the front end fills in the arguments on the back edge.

For a declaration-style `for` loop, the parameters are the integer locals
written in the statement. Fallthrough and an unlabelled `continue` pass
their current values to the update. The next test uses fresh values
([For loop, lines 18471–18530](third_party/language/specification/dartLangSpec.tex#L18471)).
The builder refuses a captured counter that would need a new cell per
iteration. Each back edge returns to a dominating header. An argument
known only on initial entry cannot fold the test on the next iteration.
In contrast, a binding known to have completed before the first test
stays bound on every later trip through the same header.

After inlining, a counted loop can have just one scalar update of the
form `a*x + b*i + c`, with `i` advancing by one. For constant signed bounds
and a positive representable trip count, compose these updates by squaring.
A segment of length `n` supplies `i+n` to the next segment. Each composition
uses the wrapping arithmetic of [int](src/sdk/std/lib/core/int.dart#L9).
If the update ends in a low-bit mask, all operations preserve that low
prefix. Reapply the mask on exit. The test and step may contain no other
effects. The pass retains the final counter and requires that replacing
the step need no more definitions than it removes. The rewritten exit
can leave an unused comparison. Follow the inputs of retained operations
and transfers back through tests and literals. Each visited definition
leaves the candidate table once. Drop only those still in it.
A dynamic trip count
still allows independent scalar calls to run on separate native threads.

```text
entry(x: DartInt, y: DartInt):
  z = int.add x, y
  negative = int.lt z, 0
  branch negative, done(y), done(z)

done(value: DartInt):
  return value
```

For unboxed signed integers, `dartc_lowering` can select a fixed-width add and
a signed comparison with zero when they preserve Dart's result over the possible
input range. Required conversions, checks or helper calls are explicit in LIR.
An AArch64 backend can then select a branch or a conditional select. Exercise
both branches, zero and the target's integer bounds through an ordinary Dart
caller with MIR optimization enabled and disabled. [First native compilation slice](https://github.com/medz/dartc/issues/247)

[Short circuit evaluation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16351-L16399)
sends only one exit of the left operand to the right operand. A condition
branches directly. A value use joins the true and false constants. A
[left shift](src/sdk/std/lib/core/int.dart#L142-L159) takes the error edge
for negative counts and returns zero at or beyond the width of the
[64-bit word](src/sdk/std/lib/core/int.dart#L9-L11). Neither target can use
a masked machine count alone.

[Interpolation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9723-L9776)
evaluates expressions in source order. When all are unboxed integers,
their [decimal conversions](src/sdk/std/lib/core/int.dart#L391-L396) have
no user effects. A borrowed UTF-8 view in the caller's frame needs room for
the literal bytes, at most 20 bytes per integer and a single length word.
Formatting from the end lets each temporary length word be overwritten
by the preceding segment. The frame and the deepest individual conversion
both count toward a typed catch's stack bound.

The SSA driver follows the resolved call edges from the Dart entry or C
exports before any optional optimization. A separately compiled caller can
use closed integer functions that do not touch isolate storage through an
unboxed word ABI. AArch64 uses AAPCS64. Linux x64 uses System V AMD64,
with six integer and eight floating-point argument registers. A record
result uses a caller-supplied buffer in x8 on AArch64 or the first integer
argument register on x64. The existing compiler handles signatures beyond
the SSA register subset. Both compilers use the C headers from `dartc_ffi`.

The CLI, Dart API and build hooks use the same selection. SSA builds the
functions it supports and the existing compiler handles the remainder.
When SSA refuses the whole program, the default build uses the existing
compiler. Callers cannot force that choice.

A mixed executable can call a supported top-level SSA body and that body
can call back. The shared signature distinguishes scalar words from live
references. Both callers use the [same heap](#heap-and-collection) even
when the other side allocates, mutates the argument or collects before
returning. The [mixed tests](test/crossing_test.dart) name emitted bodies
and require relocations for calls back into the other compiler.

| Output on macOS ARM64, Linux ARM64 and Linux x64 | Backend |
| --- | --- |
| Executable | SSA when it owns all reachable code. Otherwise mixed, or existing when no SSA fragment is linked. |
| Object or static library | SSA for a closed artifact. Otherwise mixed, with the existing compiler for the other exports. |
| Shared library | Existing compiler. |

For an executable, `--only-ssa` refuses fallback before legacy translation. `--report-backend` reports `ssa`, `mixed`, or `legacy`
after writing the image, with the fallback reason when applicable.
[Linux validation](bench/linux.md)

A closed library can also export `double root(double x) => sqrt(x)`.
The front end recognizes the resolved `dart:math.sqrt` declaration and makes
the conversion of a known integer argument explicit in MIR. Scalar signatures
travel with function bodies and calls, so the allocator can pass a double in
an FP register and preserve a live double across another call. The AArch64
`root` object contains just `fsqrt d0, d0` and `ret`. [Native measurements](https://github.com/medz/dartc/pull/327)

The [driver](pub/dartc_driver/lib/src/codegen.dart) optimizes reachable
MIR before [selecting native work](#native-parallelism). It emits fragments
in declaration order. The analyzer, its AST and mutable compiler state stay
with their owner. [C callers](test/library_test.dart)

MIR records a local integer-field literal after evaluating its fields in source
order. A projection can read that literal directly or through its final local
binding. In `(f(), g()).$1`, both calls stay in order and a projection reads the
value from `f()`. The optimizer substitutes that field value for the projection.
With optimization disabled, lowering copies the selected field. Neither mode
allocates the record. Escaping records and calls with unsupported exceptional
control flow use the existing compiler, which propagates the exception with
its stack trace. [Record evaluation and field getters](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L657-L680)

For a nonescaping ordinary object with integer fields, a generative constructor
initializes a distinct instance in its caller's frame. Dart callees can borrow
the reference, and aliases share field writes. Construction supplies concrete
receiver classes, conditional expressions join them, and a call carries them to its
callee. A single implementation is called directly. Multiple implementations
use a class-tag branch after evaluating the receiver and arguments. A missing
dynamic method passes its selector, argument names and evaluated integer
values to the receiver's Dart `noSuchMethod`. The callee can inspect the
public `Invocation` or forward it during the same call. Escaping references
require a different storage lifetime.
[Native dispatch and C callers](https://github.com/medz/dartc/pull/331)

A [function literal](third_party/language/specification/dartLangSpec.tex#L12195)
without a captured environment uses the target identity and a zero context.
[Function equality](src/sdk/std/lib/core/function.dart#L195-L213) permits
reusing a value across evaluations when the behavior is indistinguishable.
The target still distinguishes different bodies. The empty context occupies
no storage in the caller. A literal can share mutable integer cells with its enclosing
activation and with its siblings. A factory returning a local literal writes
those cells into storage supplied by the caller. A known function takes its
context directly. A choice between functions carries a target tag with the
context. Extracted methods use the receiver as their context. A call binds
arguments to the selected declaration after evaluating them in source order.
The same binding operation implements `Function.apply` on literal argument
collections. Typed handlers can receive an integer thrown across these calls
or distinguish an invalid argument list from an invalid argument type.
[Capture lifetimes, dispatch and native measurements](https://github.com/medz/dartc/pull/333)

### Top-level integer bindings

A constant integer getter becomes its resolved value. Nonconstant library
integers have one value word per isolate. An initializer runs only on a read
while its binding is absent. A separate word records whether it has been bound;
assignment binds it immediately. A constant zero needs no bound word. A fully
owned integer artifact has one root isolate and one zero-filled storage block.
The driver lays out only the words reached by its selected roots. A mixed
artifact keeps all binding storage with its owning compiler, not on the bridge.
[Late-initialized getters](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L1784-L1807)

The frontend emits calls to accessors in the order the source executes. The
driver uses normal-return summaries to find which calls bind a variable. At a
join or a shared helper it keeps only the facts true on every incoming path.
An already-bound read needs only the value word. Earlier local declarators
execute before later ones; a neighboring library initializer does not execute
merely because it comes first in the source. An unbound read outside the
supported initializer subset is refused at the initializer, not at the caller.
[Declaration order](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L1372-L1377)

A reentrant initializer must have a proven return path. The driver summarizes
acyclic callees as the proof reaches them, independently of the number of
distinct integer arguments. It checks the remaining stack before composing
each callee's writes. The proof tracks words reachable code can read.
Summaries and branch states reuse their effects until an update changes them.
A cyclic path must take known branches with signed
64-bit arithmetic and make at most one unresolved recursive call per frame.
The native backends allow a reentrant getter to add up to 4 KiB of frames
in either MIR mode, including spills and saved registers. Unknown paths and
reentry that can bind a final variable twice are refused with source locations.
[Dart stack exhaustion](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12673-L12679)

A C boundary widens signed Int32 arguments and returns the low 32 bits for an
Int32 result. Dart calls use the original word ABI. A try with catches and no
finally can use its normal body if reachable integer calls prove both
termination and at most 4 KiB of native frames from the artifact root in either
MIR mode. A self-call can contribute up to three frames when the signed
ordering of two parameters moves strictly in one direction at every call.
A deeper chain uses the compiler that emits stack checks and can handle their
errors. The stateless bridge uses the same frame allowance below its entry.
The bridge measures the bodies selected for this build, so a self-call
turned into a loop takes the same stack in serial and parallel mode.
It checks the proposed schedule against that allowance too, including
borrowed records and the longest chain of generated native services. A
call tree that would exceed the allowance keeps its original bodies.

C entries share a recursive mutex when binding state or unproven termination
makes concurrent entry observable. In a closed integer library whose exports
are all known to return, an entry that depends only on its arguments can be
ordered without that lock. Internal Dart calls do not enter it. Mixed C exports
keep the existing host admission and event handling. The platform supplies
the recursive mutex initializer for both paths.
[Host contract](https://github.com/medz/dartc/issues/223) · [Darwin recursive mutex initializer](https://github.com/apple-oss-distributions/libpthread/blob/main/include/pthread/pthread.h)

### Whole-library MIR optimization

Name resolution respects Dart libraries and their `part` files. Once a
direct call has a resolved target, `dartc_optimize` uses the available MIR
body for leaf inlining. The same cost and substitution rules apply to an
imported constructor and a local one. A declaration with only an interface
cannot be inlined. Native exports keep their ABI, and calls with an open set
of targets keep their dispatch semantics. [Dart libraries and parts](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20871-L20883)

For a private helper in a part that returns `(x, y)`, the optimizer substitutes
the evaluated arguments into the helper's MIR. Reading `_pair(x, y).$1`
then emits the same object as returning `x`. When a record crosses a surviving
call, the caller supplies space for the result. A Dart callback can borrow the
fields for the duration of its call. The native backends handle
flat records of non-nullable Dart integers, with positional fields followed by
named fields in name order. Field expressions still run in source order.
[C caller, generated code and compiler cost](https://github.com/medz/dartc/pull/330)

### Native auto-vectorization

The proposed native vectorizer in #281 would work on SSA LIR after
lowering has made element widths, loads, stores and checks explicit, and
before the ISA backend selects instructions. It finds candidate loops in the
current function's control-flow graph on demand and computes the dependence
facts needed for that candidate. Superword-level parallelism (SLP) starts
only from compatible scalar stores or loop-carried values supplied on back
edges. From those seeds it follows operands to find independent operations
that can occupy vector lanes on the selected target. Straight-line stores can
seed SLP outside a loop.

Start with a scalar `Uint32List` loop computing `dst[i] = src[i] ^ mask`.
Disjoint buffers can take a vector path with a scalar tail. With views of
the same buffer offset by one element, an earlier store can change the next
load. If a later index throws, earlier stores must still be visible.
Use scalar code wherever safe packing cannot be established. Inspect the
emitted instructions and compare throughput and code size on the same target.
Use application measurements to decide whether to enable the transformation
by default. [Scalar XOR and overlapping views](https://github.com/medz/dartc/issues/281)

### Native ISA contract

The [assembler interface](pub/dartc_isa/lib/dartc_isa.dart) takes physical
registers and byte positions. Each ISA encodes its own operands, resolves local
labels and returns a `TextSection` with final symbol and relocation offsets.
[AArch64](pub/dartc_aarch64/lib/assembler.dart) shares instruction encodings
with the SSA emitter. [x86-64](pub/dartc_x86_64/lib/dartc_x86_64.dart) widens
short jumps that cannot reach their target. When this changes the layout it
also returns the offset map for stack maps, handlers and source positions.

`dartc_aarch64` and `dartc_x86_64` implement `dartc_isa`. Each owns its opcodes,
addressing modes and encodings, and selects instructions allowed by the requested
CPU features. Both SSA emitters use the [linear scan](pub/dartc_isa/lib/allocation.dart)
and [parallel moves](pub/dartc_isa/lib/moves.dart) in `dartc_isa`. Each supplies
the allocatable and preserved registers and the argument and result locations.
The x64 emitter reserves RDX and RAX for a hardware divide and spills values
live across a call when their register class has no preserved registers.

AArch64 can write an add to a third register. On x64, LEA can compute a sum
without overwriting either input. The two-operand IMUL needs one input in
its destination, so the emitter uses the operand already there or copies one.
[Arm ADD](https://documentation-service.arm.com/static/68ffa09902789941c1920a53#page=26) · [AMD64 ADD](https://www.scs.stanford.edu/~zyedidia/docs/x86/amd-manual-v3.pdf#page=125)

## Native objects and linking

Both emitters supply a [native object](pub/dartc_object/lib/src/native.dart).
The [section assembler](pub/dartc_object/lib/dartc_object.dart) assigns a
position to each symbol. Only a closed command can offer private functions
for sharing. Taking an address or targeting an interior offset requires a
separate body. The assembler compares all bytes, symbolic relocations and
caller maps before giving two names the same position. It emits that body's
references and safepoints once. Both calls still execute. Adding a
function also resolves any import of its name. Each reference in data
is either a pointer or a signed distance between two symbols. Writers
need no knowledge of the Dart objects, dispatch tables or runtime
services that produced these references.

The native linkers place each unmodified section in the final byte buffer.
The [relocator](pub/dartc_linker/lib/dartc_linker.dart) patches bounded
views at the assigned file offsets, using the virtual address for each
instruction. ELF can append its fixup tape after the constants. Mach-O
signs the image after relocation. The original object stays immutable.

The [driver](pub/dartc_driver/lib/src/output.dart) selects the format using
the requested target. Object writers emit data sections only for definitions
they contain. Final linkers assign addresses to the same sections, including
zero-filled storage. The platform determines which pointer slots must have
bytes in the file. Mach-O chains fixups through those words. ELF can store
the values separately in its relocation table.

When `dartc_aarch64` emits a `bl` to an external function, it supplies the
instruction bytes and a call relocation with the section offset and target
symbol. For object output, `dartc_object` encodes that relocation as
`ARM64_RELOC_BRANCH26` in Mach-O or `R_AARCH64_CALL26` in ELF, according to the format selected by
`dartc_macos` or `dartc_linux`. [Mach-O relocations](https://github.com/apple-oss-distributions/cctools/blob/main/include/mach-o/arm64/reloc.h) · [ELF for AArch64](https://github.com/ARM-software/abi-aa/blob/main/aaelf64/aaelf64.rst)

For `--kind object`, the encoded bytes are the deliverable. For `--kind static`,
`dartc_object` packages relocatable objects for the host linker.
For an executable or shared library, `dartc_linker` consumes the same in-memory
objects directly. An AArch64 call to a locally bound function can be resolved
once both addresses are known. For a dynamic import, the platform writer emits
the information its loader needs to bind the call. [First linked executable](https://github.com/medz/dartc/issues/279)

For an executable the driver starts from the resolved `main`. When it owns
every reachable body, it can compile a synchronous `void` entry, ordinary
helpers and command argument reads across calls. A use check on MIR follows
the list through the closed group. An unused list needs no entry code.
Length alone takes one word. For checked element access the entry borrows
the process vector and passes the count and first argument address in
two stack words. The checked access stays in the caller. `ArgumentAt` reads
the vector pointer and one selected word. A constant index that fits the
scaled load needs no index register. A borrowed string can feed default-radix
`int.parse`.
It cannot escape or stand for a managed Dart string. This path follows
the public contracts of [Iterable](src/sdk/std/lib/core/iterable.dart#L655),
[List](src/sdk/std/lib/core/list.dart#L375) and
[int.parse](src/sdk/std/lib/core/int.dart#L425), including the hexadecimal
literal syntax in [lines 9249–9261](third_party/language/specification/dartLangSpec.tex#L9249).
The prefix selects the radix and the quotient and remainder of the maximum
magnitude. In the shared loop a digit offset must be nonnegative and no
greater than the last offset. For letters that last offset is the radix
minus eleven, so decimal has no letters. Before multiplying, an accumulated
prefix below the quotient always fits and an equal prefix accepts at most
the remainder. Each accepted digit advances one byte.
On Linux, `dartc_linux` supplies the entry that passes the initial stack's
arguments and the dynamic loader's finalizer to `__libc_start_main`.
On macOS, LC_MAIN names the C entry directly.

In `print(step(args.length, -1))`, an ordinary resolved call reaches the pinned
Dart body of `dart:core.print(Object?)`. The front end builds a body for the
argument representation supplied by the caller, including when a user function
forwards an `Object?`. Its interpolation converts an integer into a counted UTF-8
view in the caller's frame. This representation is available to calls that
borrow the view for their duration. The native slice accepts integer and
synchronous void returns; escaping string results need a different lifetime.

The standard-library body selects a callback or the default console sink.
`dartc_runtime` supplies integer conversion and the nullable callback slot.
When no reachable setter can change that slot, the optimizer can substitute its
initial null value and eliminate the unused branch. The console sink sends short
lines with one `write` and borrows long strings for `writev`. If stdout would
block, the sink waits for it to become writable and resumes at the first
unwritten byte. When the callers
establish a small upper bound on the UTF-8 length, only that many bytes plus
the newline need stack storage.

When every decimal view has just one direct console use and neither
service has other users, a closed program can build the entire line
backwards in the writer's frame. The digits and newline need at most
21 bytes. The integer travels to the writer in place of a temporary
string. Require forward edges throughout each rewritten function so
a conversion cannot move into a loop. The same digit loop and the same
short-write path serve both forms.
[Public print contract](src/sdk/std/lib/core/print.dart#L7-L18) ·
[Decimal conversion](src/sdk/std/lib/core/int.dart#L391-L396)

At a void exit, a closed command can reuse a call's null result. Check
every return of the callee. Each must either return a literal null or
terminate the command with an uncaught error. The two writers supply the
same result word on normal completion. Keep the call and all preceding
effects. Only a final null definition and its return, local or across a
jump, can disappear. Existing frame and ABI checks still disallow a tail
transfer when the callee can observe storage in this frame.

A [closed command](test/parallel/output.dart) may repeatedly call one
function with the same immutable arguments. Derive the exact trip count
from the signed induction and reject wraparound. Walk the private call
chain once in reverse. Each path must either report a command error
or end by sending one unsigned decimal value. Return that value through
the chain, using a negative result for the error. Eliminate a forwarding
call when its only result is one of its inputs. Each iteration still
checks the arguments and runs the computation. With no other effects,
an error occurs on the first invocation or never.

The owner writes identical lines backwards into at most 3968 bytes of
its frame. A flushed suffix supplies all subsequent batches, even a
short final batch. Terminals receive each line immediately. A redirected
descriptor receives only complete lines per request, with short writes
resumed from the first missing byte. This preserves order within the
command. It gives no atomicity across processes beyond the descriptor's
own guarantee. The terminal query replaces the separate exit dependency
only for fallible commands. Other commands keep the ordinary writer.
Heap use, other tasks or an unknown callee preclude this transformation.

`dartc_linker` resolves local
calls. The platform writes the ELF image or writes and signs the Mach-O image.
The unused C exports, allocator and collector are absent. [Public library declaration](src/sdk/std/lib/core/print.dart) ·
[Native runs and image sizes](https://github.com/medz/dartc/pull/292)

For the Dart function exported as `math_add`, the front end resolves the
`@Export<Int64 Function(Int64, Int64)>` annotation from `package:dartc/interop.dart`.
It associates the function's declaration ID with its `dartc_ffi` signature.
Lowering uses that signature and the target ABI to produce the callable
entry. The header writer uses the same
signature for its C declaration. A C host includes the header, links the
object and calls `math_add(40, 2)`, which returns 42. For `point_move`, the
same interface describes the struct passed by value, and the platform ABI
determines how it is passed and returned. [Dart/C boundary](https://github.com/medz/dartc/issues/269)

### Runtime support

The closure returned by `counter(10)` yields 10 and then 11. A second counter
started at 20 keeps its own state. If lowering places the captured variable on
the heap, it can emit a call to an allocation helper in `dartc_runtime`.
The language requires the closure to observe its captured variable. The choice
of storage belongs to the compiler. [Dart specification, function closurization](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13694-L13701)

### Heap and collection

An instance lives in its caller's frame unless it can outlive the call that
creates it. The front end puts an object with reference fields on the heap.
For other instances, a return, a store, a record, a callback or an
unknown call can expose an address. Starting at these uses, lowering
follows each parameter back to its arguments across calls and branches.
Each value enters the queue at most once. This takes linear space and
expected linear time in MIR values and uses, including recursive calls.
Length inference uses the same argument index but excludes parameters
with unknown callers. A program without heap objects links no allocator,
collector or tables.
[Escaping objects](https://github.com/medz/dartc/issues/352)

A closed command can also keep an entire group of allocations in a
caller's frame. For example, [an attached value](test/collection/properties.dart)
can return through a helper or remain visible through an alias while its
caller is active. The [call analysis](pub/dartc_lowering/lib/src/arguments.dart)
orders allocating callees before their callers. An activation with reference
arguments or a reference result borrows a distinct slice for each call.
The outer owner has neither. Each allocation uses the ordinary field
offsets. Each property update has space for one additional link. No
collection or generation boundary intervenes. An unreachable Dart
finalizer need not deliver an event. The operations on the registration
list still take place.

This placement requires local cells, direct calls and no access to mutable
global or foreign state. A site with storage must run at most once per
activation. A cycle among allocating callees, a backward edge in a body
with storage or total additional storage above 4 KiB keeps the normal heap.
The bound counts each owner once and charges every borrowed range to
its owner. A loop may call the owner again after it returns. The scalar
worker table stays local and workers never receive a managed operand.
Mixed code, external roots, native resources, forced collection and
unoptimized commands keep the ordinary protocol.

[The prime sieve](bench/programs/sieve.dart) holds a fixed, zero-filled
list by a final local, reads a flag and marks multiples. A local
[`List<bool>.filled(n, false)`](src/sdk/std/lib/core/list.dart#L120-L151)
or [`Uint8List(n)`](src/sdk/std/lib/typed_data/typed_data.dart#L859-L875)
can use one byte per element when all uses are known. Both use the
ordinary heap with one layout tag for these private arrays. The binding
supplies the count directly and accepts only indexed reads and writes of
the declared element type. The array records its element count. Its payload
contains no references. The constructor rejects a negative length and
checks the reservation before scaling the count.
The [index contract](src/sdk/std/lib/core/list.dart#L370-L382) requires
a nonnegative index strictly below the count. An
[indexed assignment](third_party/language/specification/dartLangSpec.tex#L16022-L16030)
evaluates its right side before the call and returns that value even
when the store keeps just eight bits. Lowering retains the owner across
calls. A pointer into its payload cannot serve as a root.

[Byte loop optimization](pub/dartc_optimize/lib/dartc_optimize.dart)
removes proved checks, forms fills, scans, counts and reduces writes.
Only the proof binding saves each intermediate graph. Each graph indexes its
blocks, definitions and incoming edges on demand. Counting and write
reduction both inspect the scan graph, where the fill and the empty
path still join. The rewritten fill uses the exit selected by counting.

The [range analysis](pub/dartc_optimize/lib/src/bounds.dart) follows
each invariant length separately. An incoming edge can only remove
facts after the first arrival. This includes the back edge of a loop.
An index-only continue path that reads a nonzero byte can
[skip a run](pub/dartc_optimize/lib/src/scans.dart). A word load requires
eight remaining bytes. The least significant marker identifies the first
zero on all three little-endian targets. When every write is zero or one
and the array has no other uses, subtracting the word from eight adjacent
ones needs no borrow. Otherwise the marker also checks the high bit of
each original byte. Partial words use individual loads. Both variants
stay on the owner thread.

For a [private binary list](test/collection/grid.dart), a loop that
only writes a fixed bit at increasing indices can [fill a progression](
pub/dartc_optimize/lib/src/strides.dart). No intermediate index may
escape. Each iteration compares the current index with the inclusive
bound, writes one flag and advances. A zero stride keeps writing the
same position. Packed storage can handle the full windows described below.

An index and its double both increase without overflow in a successful
allocation. Once either exceeds a fixed bound, a path that only
increments the index and a count per zero can [count the suffix](
pub/dartc_optimize/lib/src/counts.dart) directly. For byte storage start
with the number of remaining bytes and subtract each flag once.

[Private product tables](pub/dartc_optimize/lib/src/multiples.dart)
may omit writes proved redundant at each row. Start at row two. A row
`i` sets products `i*j` for `j >= 2`. Earlier rows already set every
product below the diagonal by exchanging the factors. Row two covers
products with an even factor, so after that row keep every other column
starting at the diagonal. A traversal that skips marked rows has the
same coverage because a previous factor covers their products too.
Check the square before starting a row, guarding multiplication itself
at the signed word boundary. All observations outside the fill retain
their order. A count-only suffix may now start when the square passes
the bound. A changed increment or another writer keeps the full fill.

When [all uses](pub/dartc_lowering/lib/src/bits.dart) of a fresh list
are binary scans, counts with the original length and constant-bit fills,
the backing bytes can hold eight elements each. A single individual access
or edge transfer keeps the original storage. The allocation still uses
the byte layout, with its physical byte count. The caller checks the
logical length. Clearing the rounded payload leaves a zero at the first
unused bit of a partial word. A scan can therefore find the first zero
in a masked word without a separate partial-word path. The trailing zero
count is 64 on a miss. The same addition gives either the hit or the
next word. Counting the set bits and subtracting from the logical suffix
also ignores the padding. AArch64 counts eight byte lanes in parallel
and sums them. The baseline x64 target adds pairs, nibbles and bytes
within the word and uses a multiply for the sum.

For a checked length expressed as the successor of a last index,
carry the index alone through the scan. An empty list has last index
minus one. Subtract 63 once from the inclusive bound to guard full
windows. AArch64 can keep a common shift operand live. On x64, an
immediate store or a bit set by index needs no register for a copied
literal. This keeps the offset in a register for the memory update.

A stride up to 56 can share a word mask across stores. Set positions
from zero through 56 spaced one stride apart, advancing by the next
position after the last one. Even at bit seven within a byte the shifted
mask fits. Only a full window permits that unaligned store. Remaining
positions use individually indexed words. Overlapping windows preserve
unselected bits. The owner thread executes each update without calls.
The [instruction selector](pub/dartc_isa/lib/updates.dart) can reuse the
address for a load, a bit operation and a store when no intermediate
value is needed elsewhere.

[Parameter binding](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12703-L12710)
gives a callee the caller's values. A
[generative constructor](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4154-L4157)
operates on a fresh instance. Both sides must therefore observe mutations
through aliases and agree on [identity](src/sdk/std/lib/core/identical.dart),
including the freedom [records](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L595-L605)
allow. A mixed call can pass a value through unchanged without knowing
how to operate on it. The driver agrees on the signature, class tags and
field order before lowering. It records the classes the callee constructs,
the fields it writes and the calls it makes back into the caller's code.

Both selectors use [one format](pub/dartc_runtime/lib/src/layout.dart).
Allocation writes a zero-extended 32-bit tag to the entire first word,
including on reuse. Dispatch and tracing read the low 32 bits. Byte four
arms the write barrier and byte five holds the mark color. Each field
takes a word. Inline storage follows a type argument and a count. Each plan gives
the allocation size before inline storage, the strong offsets, the element
width and any fields whose liveness requires a separate decision. A byte
array contributes no element roots. Every instance takes at least 16 bytes.
Two small objects may start on the same line. Each has its own color, so
marking one leaves the other eligible for tracing or weak clearing. Size
the work stack for the maximum object count, independently of line size.

A single call immediately after allocation can fill fields directly
when the leaf takes its receiver first and contains only literals and
scalar field stores on that receiver. The [inliner](pub/dartc_optimize/lib/src/leaf_calls.dart)
counts uses to avoid duplicating a long initializer. This lets lowering
omit the default stores that would otherwise precede the call. It clears
remaining holes before any read, publication or collection.

When both arms of a tag test read the same first scalar field and
perform the same arithmetic, the [leaf inliner](pub/dartc_optimize/lib/src/readers.dart)
can choose the second field by tag. Lowering selects the address before
loading because the other offset need not exist on this receiver. With
exactly two possible tags, an integral stride between the two valid
offsets can replace the comparison. For example, offsets 16 and 8 at
tags 1 and 2 give the displacement `24 - 8 * tag`. The frontend assigns
the tags of siblings with a common user superclass by increasing field
count, breaking ties by declaration order. For offsets 8 and 16 this
gives `8 * tag`, usable directly by an indexed load. Both dispatch and
layout registration enumerate classes in tag order. A larger set of
receivers still needs the comparison.
A reachable reader keeps the assigned tags even after inlining.

The [allocator](pub/dartc_runtime/lib/src/heap.dart) reserves one nonmoving
arena per isolate on first use. Objects with a live mark keep their address.
Both kinds of frame allocate by advancing the same cursor. When a request
does not fit, the allocator finds a free run, collects or extends the arena.
The reservation grows from the low end for small requests. To leave room for
long inline payloads, requests of 4 KiB or more can extend the upper end
downwards. Only the two reached portions are candidates for tracing. The
uncommitted gap between them contributes no objects, marks or roots. A
young collection cannot by itself establish exhaustion.

Before publishing a fresh allocation the owner can initialize several
adjacent words together. [`InitializeWord`](pub/dartc_ir/lib/lir.dart)
marks the exclusive stores. Linux x64 uses the reserved XMM15 for
two or more contiguous zero words, including an eight-byte tail for
an odd count. An ordinary store, a gap or a new base ends the run.

An occupancy word describes 64 consecutive 32-byte lines. Each live object
covers every line from its header through its last byte. A grant ends
before the first occupied line. Occupancy costs one byte for each 256
bytes of arena. Rounding each end of a live run to whole lines can keep
up to 24 unused bytes per end at eight-byte alignment. With only small fixed
instances, marking both endpoints can cover whole groups of eight lines at
once. Their collector needs no index. A program using only the fixed-size
services needs 88 bytes of state. The full state takes 7,808 bytes.
At full collection the heap clears occupancy for the two
reached intervals and resets the group and free-run tables with `memset`.
No clear touches the unused gap between them.

The [sweep](pub/dartc_runtime/lib/src/spans.dart) freezes the low end at
collection. A whole empty word gives 2 KiB. Any run of at least 4 KiB
contains one, even when it starts partway through a word. Find such words
first and include adjacent free lines on both sides. The line scan picks
up smaller holes and skips a previously offered run only if it contains a
whole word. A single free line can hold both words of a free-list entry.
Like all other runs, it remains available in the size index when too
small for the current request. Each cursor advances monotonically. New
growth cannot appear a second time in a sweep. Each fixed width from two
through eight words has 64 groups indexed by tag. A group takes up to
4 KiB from the end of a grant, rounded down to whole objects. Colliding
tags consume the same number of bytes, so a miss always finds the group
empty. The refill can also take a group's entire unconsumed suffix for a
general allocation before requesting more space.

At each collection the variable-size heap adds eight times the marked bytes
to the previous allocation allowance. This is the volume that would bring
an unchanged live set from a fresh full trace to the next one. Small live
sets therefore earn space gradually. The ceiling allows two such intervals
clamped to 512 KiB through 8 MiB, plus one byte per live word. At the
upper bend (512 KiB live), two equal observations earn exactly 8 MiB.
The initial 64 KiB pays for the extra eighth. This is the largest
proportional margin that still reaches the ceiling in two observations
for every stable live set of at least 32 KiB. The ceiling can fall after
a full trace. The allowance only
governs growth after reusable space runs out.

A skipped run or grant tail of at least 16 bytes joins a size index. The
first two words in free space store a link and the end address. Lengths
below 256 bytes have exact eight-byte classes. Larger lengths share a
class per exponent, in increasing order. A third word points to the last
run of the same length. The 58 classes and the position just past them
fit in one word. Shifting and counting leading zeros finds the first
nonempty class in constant time. Only the requested class can contain a
run too short to use. Search and insertion examine at most one run per
distinct length in that class. Each skip consumes a length or advances to
a higher class. Removing a run changes just its incoming link and the
occupancy bit. A split leaves a disjoint suffix. The next collection
discards the index, so no unmarked data needs a trace.

[HeapPlan](pub/dartc_runtime/lib/src/heap.dart) reserves the full index
when variable-width objects may survive an ordinary allocation. If every
emitted caller map has no live references and there are no global,
suspended, untyped or weak roots, nothing can reach a previous allocation.
A full collection can then grant the committed range again in constant
time. Advancing the grant number invalidates earlier region cursors.

A closed command with just one constant request can omit the cursor too.
[InitialGrant](pub/dartc_runtime/lib/src/initial.dart) checks all lowered
bodies. Only the command entry block may request space. No edge may
return there and no call or address may re-enter the command, trigger
another collection or expose its state. With empty caller maps and just
the allocator among the heap services, its first mapping covers exactly
the request. The link keeps state only when an instruction refers to it.
On a miss the allocator can take the requested prefix in that same step.
The [reservation](pub/dartc_runtime/lib/src/collector.dart) maps only the
arena on first use. The first and subsequent grants share a check against
the reservation. The grant limit covers both the prior extent and this
request. No other free runs compete for that range, so the same word
serves as the arena bound. State ends at the grant number, byte 39.
The range test compares word offsets because the final grant can end
inside a 32-byte mark granule.
A single live slot or register, or incomplete caller information, keeps
tracing enabled. Collection before every allocation
also keeps tracing enabled and needs only the fixed state fields.

If a closed command reaches only one variable-length array allocator
and no other code reads or advances a cursor, the empty-root case can
use the same arena base on every call. Check the length before scaling
and map on first use. Write the tag, clear all other words including
padding, then set the count. No observer reads an old extent or grant
number. Any incoming heap contract, live reference, exposed state or
forced collection keeps the ordinary allocation path.

The [image check](tool/formal_storage.dart) compares a live array across
a second allocation with fresh arrays in a loop. It reads the writable
zero-fill range in each linked ELF or Mach-O and checks both policies
against the [collector's stores](formal/lean/dartc/runtime/runs.lean).
The linker includes descriptors and frame tables only when referenced.

SSA constructors fill each field before a read or a collecting call.
They take aligned storage directly, including after a refill. Callers
that can publish an unfinished object use `HeapEntry.reserve` or a fixed
width entry. These clear the payload even when reusing a dirty run.
An array of references with a known count can use the same fixed-width
initializer and the group for its total byte size. Counts zero through
five fit in the existing rows. On a group hit the array advances only
the group's cursor. On a miss the ordinary initializer still clears
every element before the count is installed.
A call can take the place of the immediately preceding move
to X1 or ESI when the two instructions have equal size and no intervening
label. The new callee takes only the tag. It writes the count and clears
the other words, including on refill. Each used length through eight total
words costs one body. The [call check](tool/formal_allocation.dart)
reads its relocation and finds the live root at the final return address.

A descending call can construct a chain in return order when every step
only creates a private node, stores constants or the index and links the
recursive result. A fresh node may be allocated before or after the call.
No operation can publish or read the partial node. Reordering those private
allocations preserves distinct identities and all fields. A batch roots its
previous tail across a refill and writes only fresh receivers. A collection
before each allocation limits the grant to one node. The
[checker](formal/lean/dartc/optimize/chains.lean) reads the original branch,
both exits and all stores independently of the chosen layout. It checks
the resulting [MIR and lowered words](tool/formal_chains.dart).

In [lists](bench/programs/lists.dart), `repeat` forwards its length on
every iteration. [CallInputs](pub/dartc_lowering/lib/src/arguments.dart)
follows actual arguments of direct calls and block transfers, including
loop back edges. It visits each incoming list at most once per query.
A parameter of an entry point or an address-taken function is unknown.
When all producers are nonnegative literals, their largest value bounds
the request. Keep a single reservation within the smallest growth window
for variable extents (512 KiB). A zero count returns null without a
reservation. A known positive count also removes this branch and the
multiplication. A known even count needs no final unpaired store.
[Chains with several lengths](test/collection/links.dart) use the same
builder signature as other chains. Each call owns its reservation.
Unknown or larger lengths keep the 64 KiB batches and the partial tail
in each call's root map.
A live caller still needs its own roots, as in [kept](bench/programs/kept.dart).
Stress collection continues to request one object at a time.

[Trees](bench/programs/trees.dart) keeps one tree while a loop builds
and reads other trees. [Generative constructors](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4154-L4157)
require distinct identities. [Argument evaluation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13052-L13057)
preserves source order. Only private, effect-free calls that build fresh
children of equal depth can change their physical construction order.
[Lowering](pub/dartc_lowering/lib/src/areas.dart) checks all direct calls,
consumers, loop entries and updates. The entry point takes a single grant
from the shared allocator, with the retained tree first. Each temporary
lives through its last reader in one block. Neither a collecting call nor
an escaping alias can intervene. A private constructor gets the destination
as an extra word. Public signatures and the mixed boundary are unchanged.

For branching factor `k` and depth `d`, write `k^d` leaves, then append
one parent per group of `k` consecutive children. Each step reduces the
pending count by `k-1`. The last node is the root. A [read-only sum](pub/dartc_lowering/lib/src/layer_sums.dart)
must add every child exactly once and contribute a constant for each
parent and another for each leaf. All siblings have equal height and
therefore equal sums. Starting with the leaf value, follow first children
and apply `s = k * s + parent` once per edge. This counts every term
with the same [64-bit arithmetic](src/sdk/std/lib/core/int.dart#L7-L10).
Every node and field is initialized. The owner performs all of this work.
The [proof](formal/lean/dartc/lowering/layers.lean) covers both the binary
and the [ternary](test/collection/layers.dart) examples. Collection before
each allocation keeps the original individual allocations.

The driver uses the fixed word signature for heap entries and for the
symbols the SSA compiler offers to mixed callers. The same compiler
selects the reachable entries at final assembly.
On [System V AMD64](https://gitlab.com/x86-psABIs/x86-64-ABI/-/blob/master/x86-64-ABI/low-level-sys-info.tex)
only calls that may have variable arguments need a vector register count
in AL. Other symbols keep their caller's ABI.
Each allocation calls its selected service directly. Only the service
advances the cursor and clears storage. The [assembler](pub/dartc_isa/lib/dartc_isa.dart)
holds machine code in 16 KiB pages during emission. Each return address
is the end of the emitted call. Branch relaxation maps these addresses
in order. Text assembly transfers the completed bytes and drops maps for
direct calls to leaves that cannot collect.

Calls that all subtract the same constant from the counter take the
base arm together at one input. One comparison can expose that step.
Each call still constructs a distinct object, in the same order. Other
inputs take the existing arms. Copying stops at the original base arm,
which has no calls.

Fixed-size objects in a block can share one grant up to a growth unit.
Each object begins at the sum of the preceding sizes. Constants, simple
integer operations and field accesses can intervene. No collection or
region exit can observe a partial grant. Each start beyond the first is an
`ObjectAddress`, live through later calls just like the first result.
The [check](tool/formal_grants.dart) uses the [original constructors and
actual emitted code](formal/lean/dartc/optimize/grants.lean) to verify
separate identities, grant bounds and the root that survives a call.

A traversal that returns each recursive result directly can reuse its
frame if no operation borrows storage from it, including the hidden
destination of a record result. The loop can pass the same owner through
effectful calls or follow links. A fresh entry passes the initial
arguments to the block that receives each successive set of values. The
driver computes allocation effects on the resulting reachable bodies.
Lowering can compute the preceding address while reading a link. It uses
that address only on equality. A nonadjacent link, including one across
a refill, still supplies the next iteration's actual argument.

[Lowering](pub/dartc_lowering/lib/src/regions.dart) recognizes stretches
of calls whose results die within the stretch. The callees cannot publish
what they allocate. A transfer or any use in another block rules out a
local last use. The latest use of any returned reference bounds the
stretch. The [checker](formal/lean/dartc/optimize/regions.lean) reads
the other blocks and transfers independently.

Before the first such allocation the caller records
the cursor and grant number. If the grant is unchanged it can restore the
cursor on exit. A different grant keeps its current cursor. After a
collection, a remembered owner can still reference a new child even if
the program has dropped both. A refill without collection can put the
old suffix in the size index, so it cannot be given back twice. Within a
block the restored cursor and current grant can start the next stretch.
An intervening allocation, indirect call or call that may collect drops
both values. Stress mode forces each allocation through collection and
disables rewinding.

At a call that can collect, each caller describes its live references in
frame slots and preserved registers. AArch64 uses x19 through x27 and
mixed x64 uses rbx and r12 through r14. Mixed code reserves x28 or r15
for the isolate. Both emitters report the return PC after branch relaxation.
[ManagedFrame](pub/dartc_isa/lib/allocation.dart) uses each selector's
slot address calculation to order the live distances below FP. Consecutive
distances can share one mask even when slot indices run the other way.
A direct relocation to a runtime body with no calls needs no map since
that body cannot enter the collector. Indirect calls retain their maps.
During final assembly, [TextSection](pub/dartc_object/lib/dartc_object.dart)
passes each return PC relative to the text anchor and its live locations
directly to [FrameTable](pub/dartc_runtime/lib/src/frames.dart). This avoids
keeping a second list of relocated maps. Relocatable objects keep their
section-relative maps. Consecutive directory entries bound a 2 KiB slice.
A high bit starts or extends the seven-bit digits of the XOR
between successive plan offsets. Its low two bits fit in the terminal
byte on ARM64, where one slice has 512 aligned return addresses. The
remaining five bits give the PC gap in instructions. On x64 the terminal
spends all seven bits on the gap. A terminal of 31 or 127 respectively
skips that distance without selecting a plan. The prefix is empty for a
repeated plan. Each step consumes one byte. The [lookup proof](formal/lean/dartc/runtime/frames.lean)
relates the result to the ordered call sites. A plan visits slots
at word distances below the frame pointer and registers in the nearest
callee's save area. Only then does it apply this frame's saves for its caller.

Distinct plans share a single byte pool. Runs of three or more nearby
slots fit in two bytes, a starting word and an eight-bit set. Register
roots and a contiguous save area can end the plan together, in a
nine-bit set and a four-bit count. Each set visit clears its lowest bit.
Small individual saves pack a register number and a word offset together.
Scattered and distant slots keep their full locations. A known set of
frame uses lets the compiler omit operations the reader cannot encounter.

At a native boundary the walker resumes at the suspended Dart frame.
Globals and pending deliveries are roots too. Only references into the
current arena can mark objects.

For fixed layouts with no weak edges, a common reference count is an
immediate. A common object size and reference suffix then determine every
offset, so tracing needs no descriptor. A single strong field can transfer
straight to its unmarked child. Marking before the transfer still breaks
cycles. [The checker](tool/formal_collection.dart) compares actual loads in
the collector to the declared fields, including when the only reference
moves between different offsets in two classes.

A young collection starts from roots and remembered owners. An explicit
work stack follows strong fields and reference elements until no new mark
is set. Each visited object marks every line it spans. Marks survive
a young collection. A reference store into a marked owner remembers it
once, so new children survive even when the owner itself needs no tracing.
Marking sets the barrier flag. The first reference store clears it before
pushing the owner. A new object also has a clear flag, but can reach the
work stack only through marking, which sets it first. Thus only remembered
owners have a clear flag on the stack. Draining one sets its flag again
without counting its size a second time. Within a block, further stores
through the same SSA value can skip the flag check until a possible
collection. Aliases retain their own checks.
If the barrier would be a function's only call, lowering emits its mark
test and the conditional push directly, keeping the function a leaf.
A full collection switches between colors 1 and 2 and traces from roots
again. On entry an object has either the last color or zero. Recording
the new color and the barrier flag together makes the first visit distinguishable
without a second table. Weak targets are tested after strong tracing.
Growth of the live set and allocation pressure determine when to do this.
`CompileOptions.collectsAlways` forces collection before each allocation.
Guarded calls include the heap services in their stack bound.

The public [Finalizable contract](src/sdk/std/lib/ffi/native_finalizer.dart)
extends liveness to scope exit. For a local or parameter with the required
static type and for a method receiver implementing the marker, the frontend
emits a final use on each exit, after evaluating the return expression.
The use contributes to live ranges and stack maps and emits no instruction.
Objects held by these variables remain ordinary strong roots.

[Weak references and attached data](src/sdk/std/lib/core/weak.dart) require
decisions after tracing. A [closed caller](test/collection/properties.dart)
can pass an Expando or return a WeakReference of a known object type.
The handle is an ordinary strong root. The watched field does not keep
its target alive. Each Expando is the first link in a chain of properties.
Every link has a strong successor and conditional key and value. Lookup checks
object identity and keeps looking past a cleared link in case a later
key matches. A write evaluates its operands before looking up the slot.
On a miss it reuses an empty link or inserts one after the owner. Search costs at
most one visit per link and allocates nothing. Removing a property clears
both conditional edges. Like other heap stores, writes to an old link
must remember it. The owner alone reads or modifies these chains.

The collector records weak containers in a work
vector. It follows an Expando value only when its key is alive, repeating
while a new mark was set. It then clears dead targets and queues eligible
Dart attachments for the event loop. A [closed command](test/collection/events.dart)
can attach a token of a known user class to a finalizer with a top-level
callback. Each registration strongly holds its token and successor. Its
target, detach key and owner are weak. Detach visits each link once, cuts
out all identity matches and clears the owner to cancel any queued event.
The predecessor must remember the new link. The command runs in one zone.
After main returns, it removes each pending entry before calling its
handler. A dispatch can itself collect. Its return address in the command
entry participates in frame layout even when it precedes all Dart bodies.
[Dart finalizers](src/sdk/std/lib/core/weak.dart) permit zero deliveries.

[Native attachments](src/sdk/std/lib/ffi/native_finalizer.dart) remain
rooted until detached or retired. A [closed resource owner](test/collection/leases.dart)
can obtain the C library's allocation and release functions through
[`DynamicLibrary.process`](src/sdk/std/lib/ffi/dynamic_library.dart).
For these known symbols the executable binds the host C calls at link
time. A size, an address and a callback each occupy one ABI word. Only
calls can observe these function values. A returned native address and
the callback are never traced as Dart objects.

The registry holds each obligation independently, including repeated
registrations of the same token. Detach compares both owner and key
by identity. The registry stores the length of a prefix whose keys are
all null. A non-null detach key cannot match this prefix. An append
leaves its keys unchanged and a weak clear can only extend the safe
range. A detach reads and compacts the suffix. Collection and shutdown
start at zero. All three share a single forward walk with two cursors,
placing each retained null-key entry at the end of the prefix and
moving any displaced keyed entry to the next free slot. The order of
independent registrations can change. The next write can reach at most
the slot just read. The count fits in the high four bytes beside the callback guard.
Even at the minimum object size the reservation admits at most 2^29
registrations. A command publishes a charged record and accounts for
it before any other operation can observe it.
Cancellation and retirement both erase the obligation and debit
its external byte charge. Only retirement invokes the callback, after
consuming it. Normal shutdown closes outstanding registrations after
the final Dart event, including any made by that event.
The owner alone allocates, handles roots and accesses managed objects.
Independent scalar work remains eligible for parallel execution.

In an optimized command, a fresh `Finalizable` local can carry its own
native obligations. The entry executes once, the target cannot escape,
and a lexical use keeps it alive through the only ordinary exit. An
attachment either has no key or uses this target. All registrations
and detaches in the entry name one owner. The last detach cancels
every preceding keyed attachment, leaving the other callback and token
pairs in evaluation order. Each surviving pair runs at the end of the
scope. The external byte hint then needs no registry entry. A command
that can exit through argument processing keeps the registry, as does
a build collecting on every allocation. The same registry handles
targets passed elsewhere or transferred between frames.

Before choosing storage, the command can expand a single-block factory
at its sole direct call if only field reads use the result. Forwarded
addresses stay visible to thread planning. The result keeps the call's
value number. The [checker](formal/lean/dartc/optimize/products.lean)
compares the ordered effects and result for arbitrary inputs and checks
that all other instructions and edges stay intact. After placement, reads
of private frame slots can use the last stored value in that block. Reading
an unwritten slot, storing a reference or exposing the address precludes
that substitution. The thread planner sees the resulting operations.
Only an independent scalar computation can move to a worker.

For the `markdown` executable, start at `main` and include the required startup
code. The front end resolves the application and its library dependencies.
Declarations and MIR record references to functions, initializers and data.
Indirect calls retain every implementation they may invoke. Lowering records
any helper or metadata references introduced by the chosen representation.
The driver supplies the resulting definitions and their dependencies to the
output stage. The native linker's layout shows which runtime code and data
occupy space in the executable. A self-contained object or archive includes
the private definitions reachable from its exports. [Application workloads](bench/README.md) · [Runtime dependency accounting](https://github.com/medz/dartc/issues/274)

### Main stack on Linux

An executable with checked frames must establish a stack limit before
calling Dart. On Linux the [driver](pub/dartc_driver/lib/src/linux_stack.dart)
reads [RLIMIT_STACK](https://man7.org/linux/man-pages/man2/getrlimit.2.html)
and uses the [process map query](https://github.com/torvalds/linux/blob/v6.11/include/uapi/linux/fs.h)
to find the first mapping covering or following the current frame address
minus the soft limit. If it contains the frame, nothing separates this
mapping from the probe. Subtracting the limit in whole pages from the
mapping's upper bound gives a lower bound at or above the probe. Accept it
only if it lies at or below the mapping. The caller still reserves 128 KiB
above this bound and retains its overflow checks.

An unlimited or unusable limit, another mapping in the way, or a failed
query uses [the thread's attributes](https://man7.org/linux/man-pages/man3/pthread_getattr_np.3.html).
If neither source yields a bound, startup fails. Exports, C callbacks
and workers still query their own stacks. The driver includes no map
path or query code without a call from Linux command entry.

## Native parallelism

On macOS ARM64, Linux ARM64 and Linux x64, `--parallel` enables the same
[analysis](pub/dartc_optimize/lib/src/scalars.dart) on optimized MIR.
The [front end](pub/dartc_frontend/lib/dartc_frontend.dart) identifies
scalar signatures. An integer register alone could hold an address.
The analysis accepts terminating, bounded call trees free of exceptions
and observable effects. A worker can use its own frame, local records
and scalar fields. It cannot enter the managed heap, touch bindings,
invoke unknown code or submit another batch.

[Independent calls](pub/dartc_optimize/lib/src/parallel.dart) in a block
can share a batch. [Dart evaluates arguments in source order](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13052-L13057).
An effect, a possible exception or an unknown call ends the group.
For `f(n) * 3 + g(n + 1)` the addition in the argument
runs before launch and the product waits for both results. If that product
feeds `g`, the calls stay in order. A [counted sum](pub/dartc_optimize/lib/src/reductions.dart)
can also split on its own when the term depends only on the index and
scalar arguments that never change. The exit must return the unmodified
accumulator. Each slice reads the invariant arguments once from the
caller's record. The term can call other proven scalar functions.
For a tail recursion that passes its own accumulator,
each slice starts at zero and the caller adds the initial value once.
The partial sums combine with [wrapping 64-bit addition](src/sdk/std/lib/core/int.dart#L7-L10).
A recurrence that uses a previous result to compute the next term keeps
its original order.

Before scheduling, the same recurrence analysis can eliminate two adjacent
sums. With equal seeds and invariant arguments, `S(n) - S(n - 1)` is the
last term for positive `n`. If that term is the index or an invariant
argument, the inliner can use its value directly. Literals, masks and
non-overflowing additions can establish the positive bound at a call.
Other callers retain both sums and remain eligible for parallel execution.

[Byte transfers](pub/dartc_runtime/lib/src/transfers.dart) use the same
scheduler. The SDK checks bounds and representations before lending
isolate-owned bytes. Only disjoint ranges can split. Overlap retains
[`List.setRange` semantics](src/sdk/std/lib/core/list.dart#L811-L817) through a single
`memmove`. External buffers stay on the calling thread. The
owner keeps both arrays alive until all slices finish. This relies on
stable storage throughout the synchronous transfer.

### Scheduling and lifetime

The [policy](pub/dartc/lib/src/api/options.dart) counts helpers in addition
to the caller. Static costs eliminate short calls and dynamic counts set
useful demand. The [runtime](pub/dartc_runtime/lib/src/threads.dart) limits
that demand to the configured maximum and the greater of the resident
count and the [current CPU estimate](pub/dartc_runtime/lib/src/capacity.dart).
The process samples capacity at most once a second while work is available,
including the calling thread's CPU affinity on Linux. A single CPU can
time-share a helper. High load can leave all work with the caller.
A slow thread start curbs further expansion. Fixed teams skip the queries.

A [pool](pub/dartc_runtime/lib/src/pool.dart) grows on demand. The caller
claims the first slice. Each participant then takes more work under a
mutex and computes outside it. At most four slices per participant per
range allow faster cores to take more work. The last publication wakes
the caller. The table and arguments are borrowed only until that barrier.
Busy callers use the serial path. If no helper starts, all work runs in
source order. A partial team can finish the batch.

Idle helpers sleep on a condition variable. Smaller batches admit only
the needed helpers. A drop in CPU availability retires excess helpers
and joins them before reusing the pool. An
executable registers cleanup at process exit. A C entry uses a scoped
pool and joins before returning to its host. No helper, pool or thread
imports are needed for an image with no selected work.

### Self-hosting

Native dartc uses the generated mechanism for its own eligible work,
including large internal byte transfers. The old isolate dispatcher and
its worker option are gone. Front-end resolution, heap-dependent compiler
passes and ordered artifact assembly stay with their owner. Mixed builds
keep only the [bridge MIR and its symbols](pub/dartc_driver/lib/src/bridge.dart)
after translation. The resolver returns before machine code generation,
so its syntax trees and the machine program need not coexist. Actual
imports from the caller still select the bridge bodies to emit.

The public Dart binding can separately isolate a blocking call into the compiler
library. That boundary has no role in scheduling a batch.

[Measurements and coverage](bench/parallel.md) · [Formal checks](formal/README.md#native-call-groups-and-ranges)

## Integration with the existing compiler

Introduce packages in `pub/` as concrete programs need their capabilities.
During development, the compiler in `src/` calls them through its normal
compilation path. All three targets use mixed builds by default for
executables, object files and static libraries.

The order describes **responsibilities to replace and code to delete**.
Implement each capability independently in its owning package. Follow
the existing calls through `dartc_driver`. A change retires old code with
its last caller. Copying files, rewriting their algorithms in LIR, exposing a
second driver bridge or loading legacy code as a private SDK library would
leave the existing implementation in charge.

1. [Object writing, archives and linking](https://github.com/medz/dartc/issues/362)
   now run in `dartc_object`, `dartc_linker`, `dartc_macos` and `dartc_linux`
   for all three targets. Both emitters supply a `NativeObject`. SSA assembles
   its text from fragments. The existing emitter supplies a `TextSection`
   from the selected assembler.
2. [Instruction encoding](https://github.com/medz/dartc/issues/363) runs in
   `dartc_aarch64` and `dartc_x86_64` through `dartc_isa`. The selectors in
   `src/lib/src/emit/` still choose the instructions, registers and calling
   conventions for the existing compiler.
3. [Shared heap](https://github.com/medz/dartc/issues/364). Use the
   [SSA heap](#heap-and-collection) for both sides of a call. One layout,
   allocator, stack-map contract and collector must keep values alive across
   both kinds of frame. Exercise allocation, reference stores, weak edges
   and forced collection in both directions. Delete the old collector.
   Type tests, unwinding and other unrelated services under `src/lib/src/heap/`
   retire with their callers in step 4.
4. Functions move one by one: `pub/` builds every function it supports. Once it
   covers a construct for all types, the matching part of
   `src/lib/src/translate/` goes.
5. `hir/`, `lir/`, `lower/` and `optimize/` go when `translate/` no longer feeds
   them.

A mixed call can pass values, allocate, collect and store references in
either direction. A body that needs an unsupported operation stays with
the existing compiler. The conformance run in mixed mode reports, for each
test, which backend built it and the share of functions `pub/` built.
For the first native slice, run an ordinary call between
migrated code and code built by the existing compiler,
then link the object into its native host. [First native slice](https://github.com/medz/dartc/issues/247)

An object migration test names the Dart bodies the SSA compiler must emit.
The normal library driver checks their fragments, not just the selected mode.
A pure object rejects legacy machine-code generation. A mixed object may
keep a legacy C adapter even when its Dart body is new. Keep the expected
names in the fixture, not in the driver's ownership plan.
[Native object tests](test/library_test.dart)

Delete the legacy implementation. A cutover may require an existing
caller to invoke the new API directly through `dartc_driver`, as in #364.
Identify and agree on those calls before editing. Never introduce an
adapter or a second implementation. The [base comparison](tool/acceptance.dart)
rejects new files under `src/`, growth and detectable transfers into
`pub/`. It lists changed callers for review. The
[code rules](test/code_rules_test.dart) record the files and lines left.
Retire `src/` when the compiler refactor is complete and the
upstream standard-library copy has moved to `std/`. [Migration roadmap](https://github.com/medz/dartc/issues/244)
