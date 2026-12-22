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
| `fuzz/` | A workspace package that runs generated programs through dartc and the official `dart`. A difference raises a question that the specification answers. |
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
| `dartc_assets` | Decides where executables find the code assets they reference: reads `--asset` supplies, checks each library against the target, and places it in `lib/` beside the executable for [native lookup](#code-assets). |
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
| Object, static archive or shared library | Require the exported Dart bodies in `SsaObjectContract`. Link or load an independent caller with the generated header and call every export. Run the ordinary and strict commands with `--report-backend`. Name any remaining adapter. |

Cross-generation checks bytes. Emulation checks behavior. A successful fallback,
a skipped fixture or an uncalled symbol cannot establish native SSA execution.
Keep these cases separate in the report. The [command](test/command_test.dart),
[mixed](test/crossing_test.dart) and [library](test/library_test.dart) tests
exercise the distinct contracts.

Match equivalent optimized C in speed and size on each host. Beating it is
not a goal.

Deliver [native parallelism](https://github.com/medz/dartc/issues/392) with
each capability. Demonstrate actual overlap on eligible work, a required
serial case and the cost including startup and join.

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

The skipped edge of a [logical expression](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16372-L16391)
passes the old binding. If the right operand always throws, that edge
alone supplies the result, false for `&&` and true for `||`.
Each throw passes the bindings at that point to its handler. If checking
the right operand of an assignment throws, the previous binding survives.
Only a closure that shares a variable needs a capture slot.

In a closed call, a [wildcard](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.7/wildcard-variables/feature-specification.md#L116-L138)
in `catch (_)` binds no exception object. The first
[matching clause](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19195-L19286)
receives each supported exceptional exit. All exits reaching that wildcard
share one block. Observing an error object or trace still requires its
representation.

For a declaration-style `for` loop, the parameters carry the uncaptured
locals written in the statement. Fallthrough and an unlabelled `continue`
pass their current values to the update. An update that throws has no
back edge. The loop can still exit at its test. The next test uses fresh values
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
With a dynamic upper bound and a zero start, a pure loop can process
whole groups and leave the remaining iterations to the original loop.
If an addition observes each masked value, take the first difference
`d = x' - x`. Then `d' = a*d + b` modulo the mask plus one. The
[optimizer](pub/dartc_optimize/lib/src/affine.dart) derives each prefix
from the same `x` and `d` and masks it before the addition. When a shifted
add can compute the scalar update directly, it can instead keep the mask
off the recurrence. Both forms retain the original empty range and
permit independent scalar calls to run on separate native threads.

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

A command starts with its entry and queues each requested specialization
once. Only an [open library](pub/dartc_driver/lib/src/bridge.dart) needs
independently callable entries, class tags shared with its clients and
Dart imports. It follows the original call graph for field stores. A
constructor can disappear during inlining while its write still changes
a client's dispatch. Reachable emitted code determines the actual symbols
and relocations. The client owns its own dependency graph.

The CLI, Dart API and build hooks use the same selection. SSA builds the
functions it supports and the existing compiler handles the remainder.
When SSA refuses the whole program, the default build uses the existing
compiler. Callers cannot force that choice.

A mixed executable can enter an SSA top-level function or a concrete
method and call back in the same activation. For example, the
[generated caller](test/crossing_test.dart) calls `work`, which evaluates
`low` before `high`, calls `relay` and then reads a binding that `relay`
just changed. [Evaluate arguments in source order](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13052-L13057)
before [binding names and filling defaults](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13330-L13368).
Dispatch selects the method on the actual receiver. The
[entry](pub/dartc_frontend/lib/src/entries.dart) is keyed by the resolved
declaration. The receiver precedes the parameters in declaration order.
An entry requiring a hidden type argument, a covariant check or a
specialized calling convention stays with the compiler that supplies it.

An imported function can call straight back to a register-only SSA
expression. For example, `relay` calls `digit` and `stamp`. The
[assembler](pub/dartc_isa/lib/call_layout.dart) can place a single-use
body directly at that call after the caller has prepared its arguments.
The same instruction selector leaves the result in its ABI register and
falls through. A call, allocation, write, second return, spill or saved
register precludes this substitution. Branches, symbols, handlers and
surviving stack maps follow the final instruction positions. Tests check
the placed bytes separately from actual call relocations in both directions.

Non-nullable `int`, `bool` and `double` use scalar words or floating-point
registers. A general Dart value occupies a traced reference slot. An
opaque argument can be returned or forwarded without inspecting its
representation. A local specialization can still use more precise types.
A [return expression](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12713-L12727) is observable
[even through a void result](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22873-L22880) when a caller casts it.
For example, an integer returned through such an entry uses a shared
heap object. Both callers use the [same heap](#heap-and-collection) when
the callee allocates, mutates an argument or collects before returning.

An allocation with a fixed one- or two-word payload can use the
[shared cursor](pub/dartc_runtime/lib/src/heap.dart) at the call site.
The header and any unwritten payload are initialized before the result
escapes. A word needs no clearing only if a consecutive full-word store
through the result or its copy initializes it before any other operation.
When the run is full, the original call still has both arguments, its
live roots and its return address in the final frame table. Forced
collection always takes that call, including the first allocation.

An imported Dart call can throw, collect or change observable state. It
ends a parallel group and executes on the caller thread. An open integer
[print](src/sdk/std/lib/core/print.dart#L7-L19) calls the public function
so that the caller's zone can intercept it. For an escaping
[throw](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L11764-L11783) the error remains live across
[trace capture](src/sdk/std/lib/core/stacktrace.dart#L35-L42).
[Error.throwWithStackTrace](src/sdk/std/lib/core/errors.dart#L101-L117)
preserves the object and trace contents. Trace identity is unspecified.
A [handler](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19230-L19286) depending on unknown imported effects
stays with its existing owner. The open library checks that proof before
inlining. The mixed tests require the named native bodies and relocations
in both directions and execute a separately compiled strict control.

| Output on macOS ARM64, Linux ARM64 and Linux x64 | Backend |
| --- | --- |
| Executable | SSA when it owns all reachable code. Otherwise mixed, or existing when no SSA fragment is linked. |
| Object, static or shared library | SSA for a closed artifact. Otherwise mixed, with the existing compiler for the other exports. |

For every output, `--only-ssa` refuses fallback before legacy translation. `--report-backend` reports `ssa`, `mixed`, or `legacy`
after writing the image, with the fallback reason when applicable.
[Linux validation](bench/linux.md)

A closed library can also export `double root(double x) => sqrt(x)`.
The front end recognizes the resolved `dart:math.sqrt` declaration and makes
the conversion of a known integer argument explicit in MIR. Scalar signatures
travel with function bodies and calls, so the allocator can pass a double in
an FP register and preserve a live double across another call. The AArch64
`root` object contains just `fsqrt d0, d0` and `ret`. [Native measurements](https://github.com/medz/dartc/pull/327)

The other [elementary functions](src/sdk/std/lib/math/math.dart#L136)
and floating [remainders](src/sdk/std/lib/core/num.dart#L126) have
[Dart definitions](pub/dartc_runtime/lib/src/numbers.dart) that build scalar
IR. Both emitters submit their existing `NativeObject` to
[linkNativeExecutable or writeNativeLibrary](pub/dartc_driver/lib/src/output.dart).
Each `dartc:math.<name>` call requests the target ABI of the corresponding
[NumericFunction](pub/dartc_ir/lib/ssa.dart). The driver includes each
reachable body and its read-only data once. Arithmetic has no system
math library dependency or lookup. An integer power with a nonnegative
integer exponent keeps its integer result. The runtime decides the sign of
a variable integer exponent before boxing the result.

Truncating division reduces the significands as integers. The Euclidean
operation applies its sign and zero rules to that residue. Large angles
use just the digits of 2/π that can affect the quadrant and reduced angle.
The elementary functions use separate binary64 operations to preserve
low terms during reduction and polynomial evaluation. They do not assume
fused multiply-add or reassociation. [C boundary cases](test/library/numbers.c)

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

### General Dart values

The caller in [#360](https://github.com/medz/dartc/issues/360) passes an
integer, a String, null or an instance to the same assertion. A successful
check may need only a comparison. A failure can call the receiver's Dart
code, build a message and throw. Both paths must work before optimization.

At a closed call, preserve the known scalar signatures above. When different
representations meet, [MIR](pub/dartc_ir/lib/mir.dart) makes the conversion
explicit. A parameter, result, block argument, field or captured variable
then holds one [general word](pub/dartc_ir/lib/ssa.dart). `Object` excludes
null. `Object?` and `dynamic` admit it. The static type still determines
which member checks are required. A function and its
[`call` method](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22484-L22488)
return the word of the actual target, even through a wider function type.
When targets disagree, convert each result at the join.

Evaluate the receiver and arguments in
source order, then check the selected entry, including covariant parameters.
An assignment evaluates its right operand once and returns that value even
when storage requires a conversion. A missing selector or an argument shape
mismatch can reach [noSuchMethod](pub/dartc_frontend/lib/src/invocations.dart).
The call site fixes the selector and argument names. The invocation holds
the evaluated arguments in order, with a traced layout if any can be a
reference. A failed type check on a matched entry raises a type error.

| Word in a closed SSA program | Interpretation |
| --- | --- |
| 0 | null |
| 2 or 6 | false or true |
| Odd | Signed integer `n` encoded as `2*n + 1` for `-2^62 <= n < 2^62` |
| Nonzero, eight-byte aligned | Object with a class tag, including immutable data and numeric boxes |

[Lowering](pub/dartc_lowering/lib/src/general.dart) checks an integer by
decoding the tentative word. A larger integer or a double gets one raw
payload word. A known double keeps all its binary64 bits in either form.
Open calls retain the [mixed entry contract](pub/dartc_frontend/lib/src/entries.dart).
An opaque reference can be forwarded, assigned to a compatible local or
compared with null. Both ABIs encode null as zero and use the
[same heap](#heap-and-collection). Only the closed program interprets
the tags of its general words.

For a result such as `value != null`, the zero test of the comparison bit
is its logical inverse. If this is its only use and the result must be a
word, both targets can emit the inverse condition directly. A shared bit
still has to preserve its original meaning.

The [#360](https://github.com/medz/dartc/issues/360) layout comparison on
macOS ARM64 used 4,194,304 conversions through mutable cells. The table
gives median milliseconds across eleven runs before scanning the cells.

| Inputs | Specialized | Tagged | Discriminant and payload | Boxed |
| --- | ---: | ---: | ---: | ---: |
| Integers | 7.29 | 10.39 | 8.34 | 11.44 |
| Mixed immediates and constants | — | 16.91 | 12.28 | 17.14 |
| Including large integers and doubles | — | 17.70 | 12.85 | 16.87 |

The pair trades faster decoding for twice the slot width and a second
argument or result word. Specialization avoids conversions on known paths.
Tagging keeps the existing one-word tracing and call contract. It needs
no box in the first two rows, and boxes three of every eight inputs in the
last row. These measurements compare storage choices in isolation. The
native programs also exercise dispatch, capture and collection.

[Dispatch](pub/dartc_frontend/lib/src/dispatch.dart) grows with the classes
and scalars converted at reachable boundaries. A method reached this way
can introduce further values. Drain the pending declarations and rebuild
dispatchers only as the finite set of needed operations or represented
kinds grows. [Projection](pub/dartc_optimize/lib/src/projections.dart)
visits a connected group of block arguments once. It can replace a general
word with a scalar only when every origin and observer agrees and the
selected path is pure. When the next iteration consumes that scalar,
[lowering](pub/dartc_lowering/lib/src/choices.dart) can select between
private, effect-free arms. If equality tests and a default cover the
combinations of a bit mask one for one, each level of a balanced decision
tests one bit. This shortens the chain without adding selects or a table.
Shared conditions and sparse choices keep their original tests.

A [checked recurrence](pub/dartc_optimize/lib/src/checked_updates.dart)
can group equal integer updates until a possible deviation. The proof
stops at the first repeated block, unknown test or effect. Unequal inputs,
the exceptional iteration and any tail still execute the original checks.

[Equality](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16456-L16471)
evaluates both operands, handles null, then uses the left operand's operator.
Even a reference compared with itself can run an override. NaN compares
unequal to itself and the two zero signs compare equal.
[Identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8567-L8598)
uses integer values and double bits, including zero signs and NaN payloads.
[Constants](pub/dartc_frontend/lib/src/constants.dart) intern children before
parents and address them by relocation. A shared child needs one visit
even when many paths through the constant graph lead to it. [Record identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L773-L782)
allows a negative answer even with matching fields. Both operands still run.

[String](src/sdk/std/lib/core/string.dart#L7-L35) contains immutable UTF-16
code units. A [String object](pub/dartc_runtime/lib/src/strings.dart)
holds a byte count and one byte per unit if every unit fits, otherwise two.
Concatenation widens narrow parts as needed and preserves zero padding.
This invariant lets equality compare tag, size and payload. A
[slice](https://github.com/medz/dartc/blob/3c824c52/src/sdk/std/lib/core/string.dart#L354-L367)
copies its units at the width of its source, so a wide slice can hold only
narrow units, and a program with slices compares unequal widths by unit. A
slice read only for its length and units [borrows](pub/dartc_optimize/lib/src/string_slices.dart)
from its source. A UTF-8 view
borrowed by a writer must keep its owner alive for the entire call.
MIR retains the parts until lowering. A [single-use join](pub/dartc_optimize/lib/src/string_outputs.dart)
of constants and integer conversions consumed only by a write can use
frame space included in the stack bound. Adjacent literals combine before
encoding so a surrogate pair can span two parts. The operands and any
user conversions retain their evaluation order.

- [#251](https://github.com/medz/dartc/issues/251) can use a traced slot
  and the store barrier for heterogeneous elements.
- [#254](https://github.com/medz/dartc/issues/254) can recover the code-unit
  length from the byte count and width, including unpaired surrogates.
- [#255](https://github.com/medz/dartc/issues/255) can reuse String objects
  and the conversion and join operations for interpolation and buffering.
- [#257](https://github.com/medz/dartc/issues/257) can use ordinary fields,
  dispatch and propagation for error values.

Each issue owns its remaining public operations.

### Lists

A closed command keeps a [list](pub/dartc_frontend/lib/src/lists.dart) as one
object with a capacity, a reference to its storage and a length. Growth
replaces the storage, so every alias sees the same elements. Fixed-length,
growable and unmodifiable lists have the same fields and different class
tags. Reading an element checks only the index. A change also tests the tag.
`List` requires a [growable list](src/sdk/std/lib/core/list.dart) to append
and `UnsupportedError` reports an operation that a list does not allow.

The collector takes any word of traced storage for a reference. Integers and
doubles therefore use untraced words and Booleans use one byte each. All
other elements are general values. Unused traced capacity is null, and
`removeLast` clears the traced slot it leaves, so storage never keeps a
removed element alive. Appending to a full list doubles its capacity and
adds one. The appends to a list that starts empty copy fewer than twice
their number of elements. A
[runtime service](pub/dartc_runtime/lib/src/heap.dart) allocates the new
storage, copies the old elements as one block and clears only the rest.

The collector never moves an object. A loop therefore computes the address
of a list's first element [once](pub/dartc_lowering/lib/src/arrays.dart),
while the storage itself stays a root.

The front end knows the exact element type of each list expression. A list
crosses calls, fields, captures and other lists only at that type. A write
through a [covariant](https://github.com/medz/dartc/issues/226) type and a
list as an [`Object`, `dynamic` or nullable value](https://github.com/medz/dartc/issues/420)
are refused. So are a choice between lists of different types and a
constant list that a nested function reads. A local `bool` list that is only indexed keeps its
[private storage](pub/dartc_frontend/lib/src/bytes.dart) and needs no list
object. [Measurements and controls](bench/list_operations.md)

### Top-level integer bindings

A constant integer getter becomes its resolved value. Each writable
integer has one value word per isolate. A constant initializer supplies
its initial bits directly. For a computed initializer, a separate word
records whether the binding exists. A read triggers initialization only
while the binding is absent. An assignment binds it immediately.
A closed command lays out just the words reached from its roots. In a
mixed artifact the owner assigns the final value and flag offsets to the
same [binding](pub/dartc_driver/lib/src/bridge.dart) used by both callers.
An opaque call invalidates a cached read. Only an uninterrupted sequence
of local arithmetic and binding accesses can carry a stored value around
a loop.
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
Int32 result. Dart calls use the original word ABI. Before inlining, the
driver checks that a function with an omitted handler and its callees
return without throwing. Inlining can erase the call that names the
handler. The driver checks the selected bodies separately for a bound
of 4 KiB of native frames from the artifact root in either MIR mode,
including copied code. A self-call can contribute up to three frames when the signed
ordering of two parameters moves strictly in one direction at every call.
A deeper chain uses the compiler that emits stack checks and can handle their
errors. An open library uses the same frame allowance below its entry.
The driver measures the bodies selected for this build, so a self-call
turned into a loop takes the same stack in serial and parallel mode.
It checks the proposed schedule against that allowance too, including
borrowed records and the longest chain of generated native services. A
call tree that would exceed the allowance keeps its original bodies.

C entries share a mutex when binding state, a managed heap or
unproven termination makes concurrent entry observable. In a closed
integer library whose exports are all known to return, an entry that
depends only on its arguments can be ordered without that lock.
Internal Dart calls do not enter it. Mixed C exports keep the existing
host admission and event handling. The platform supplies the recursive
mutex initializer for those.

On Linux another entry may hold the lock forever. A
[bounded, total integer computation](pub/dartc_driver/lib/src/export_order.dart)
can still run independently. Its result takes its place in the call
order at an aligned acquire read of the free lock after C conversion.
A busy lock sends it through the same wait queue as an exclusive call.
Other calls retain exclusive access throughout their observable work.

A Linux library that never calls C owns a plain futex word: zero is free,
one held and two held with a contender waiting. On x64 each entry takes
the word itself with `LOCK CMPXCHG` and releases it with `LOCK DEC`, so an
uncontended call makes no call for the lock. A held word sends the entry to
wait, and a release that leaves one finishes freeing the word and wakes a
contender. This is the third mutex of [Drepper, *Futexes Are
Tricky*](https://www.akkadia.org/drepper/futex.pdf). A host C library may skip
its own atomic operations while its process has one thread. A library
image cannot know that, so its entries always make both accesses.
[Host contract](https://github.com/medz/dartc/issues/223) · [Darwin mutex initializers](https://github.com/apple-oss-distributions/libpthread/blob/main/include/pthread/pthread.h)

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

### Loops

A counted loop that links each new instance to the previous one becomes a
single [chain](pub/dartc_optimize/lib/src/chain_loops.dart). Code after the
loop reads the chain and the counter through a join, never the header's
entry values.

A String never changes, so one read of its [length](pub/dartc_optimize/lib/src/reads.dart)
serves everything it dominates, and a read in a loop's header moves before
the loop. A check that repeats the loop's own test against that length
disappears.

Loop variables that start equal and take equal steps
[are one variable](pub/dartc_optimize/lib/src/pressure.dart), such as the
length of a list built by one append per trip and the counter. A sum used in
one other block is computed there, so no register holds it across the calls
in between.

Lowering [counts](pub/dartc_lowering/lib/src/count_down.dart) a counter
that only steps by one below an invariant bound down to zero. On AArch64
and x64 the decrement's own flags decide the branch. A
[walk](pub/dartc_lowering/lib/src/chains.dart) of adjacent instances
compares the loaded link with the address before the current one and
continues without waiting for the load. The cold edge passes the trip's
values on, so none of them stays live past its block and the sum keeps one
register.

A field, class tag or array element that nothing has changed since it was
last [read or stored](pub/dartc_optimize/lib/src/loads.dart) keeps its value.
Two values can name one object, so a store changes that field of every
owner. An array element is never a field. A call or an allocation can change
everything. What a loop cannot change is read before it. A field that every
way to the loop's header knows, although the loop stores it, travels in a
block parameter. The stores stay in place. Once two checks of one index read
the same length, the [index facts](pub/dartc_optimize/lib/src/bounds.dart)
drop the second one.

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

The native linkers assign file offsets and virtual addresses before writing.
The [relocator](pub/dartc_linker/lib/dartc_linker.dart) copies only sections
that need patching. The command streams the sections to a temporary file.
Mach-O hashes pages in file order and appends the signature. Once the last
write succeeds, the command publishes the executable with a rename. In-memory
clients can collect the same sections into one buffer.

Mach-O objects, libraries and executables use the same
[build version](pub/dartc_object/lib/src/macho.dart). The minimum system is
macOS 11.0. The target SDK ABI is macOS 27.3. System libraries can use this
field to select compatibility behavior. Both versions are fixed for the
target so a Linux host writes the same command as a macOS host.

The [driver](pub/dartc_driver/lib/src/output.dart) selects the format using
the requested target. Object writers emit data sections only for definitions
they contain. Final linkers assign addresses to the same sections, including
zero-filled storage. A command that only loads C functions and starts with
empty callback state needs writable addresses but no initial pointer bytes.

On Mach-O, when the only initial words between the code and the link tables
are consecutive imports, [bind instructions](pub/dartc_macos/lib/src/format/fixups.dart)
give the loader each name and advance one slot. The slots occupy zero-fill
space in `__DATA_CONST`, read-only after binding. The link tables follow
the code in the file. Images with initialized objects retain in-place
chains for pointer fixups. Both layouts keep the same signature pages.
[Mach-O segments and binding opcodes](https://github.com/apple-oss-distributions/xnu/blob/main/EXTERNAL_HEADERS/mach-o/loader.h)

On both Linux targets the smallest page is 4 KiB. When code already
starts in the first file page, its executable mapping also contains all
headers, tables and constants. The [ELF layout](pub/dartc_linux/lib/src/elf_layout.dart)
omits the duplicate mapping and its program header. If a full page
precedes the code it retains a separate read-only segment.
[Linux ARM64 page sizes](https://github.com/torvalds/linux/blob/master/arch/arm64/Kconfig#L1450-L1486)

ELF records pointer values in its relocation table. When all writable storage
starts at zero, the last [load segment](pub/dartc_linux/lib/dartc_linux.dart)
extends beyond its file bytes. RELRO ends at a page boundary and the first
writable word starts there. Initialized writable bytes keep a separate
mapping. [ELF program headers](https://gabi.xinuos.com/elf/07-pheader.html)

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
On macOS, LC_MAIN names the C entry directly. On Linux the
[entry](pub/dartc_linux/lib/src/start.dart) depends on the imports left
after binding the services of the reachable program. A hosted command
passes the initial arguments and the loader's finalizer to
`__libc_start_main`. A closed command enters from the kernel.

### Linux programs without imports

The driver follows calls from the emitted code, including other services
called by a service. On Linux it supplies only those
[kernel calls and machine operations](pub/dartc_linux/lib/src/syscalls.dart).
For example, a scalar C export needs no allocator. An export with a heap
maps its pages directly and uses its own lock. An open program gives the
compiler's private calls distinct names, so a surrounding caller can still
use its own allocator, thread library and errno.

For [process handles](src/sdk/std/lib/ffi/dynamic_library.dart#L12-L16)
the front end records the native declaration as well as the symbol name.
If every open denotes the process and every lookup names the matching
allocator or deallocator, the [driver](pub/dartc_driver/lib/src/foreign.dart)
can bind the addresses locally. A checked `lookupFunction` can give the
address a [pointee type](src/sdk/std/lib/ffi/ffi.dart#L40-L43). The native
and Dart signatures must agree, and the allocation still takes
[`Size`](src/sdk/std/lib/ffi/c_type.dart#L539-L575). The finalizer has its
own `Pointer<Void>` contract. Each handle keeps its own open bit, shared
by its aliases. Once a lookup has a local definition, calls to that
address use the same word ABI directly. A named library may supply its
own functions with those same names. Any named open or arbitrary lookup
keeps the host's symbol resolution and allocator pair together.

When a closed command uses both allocation and release, one 64-bit
occupancy word can describe a minimum Linux page of storage in 64-byte
slots. Only the owner can reach them, including through a native
finalizer. A set bit means the slot is live. For a non-full word `w`,
`w | (w + 1)` sets just its lowest clear bit. The trailing zero count of
`~w` gives the slot index. Release clears that bit. The storage is
zero-filled by the kernel and carries no bytes in the file. Align its
start to 16 bytes after the word. A larger request or a full word uses
a separate mapping with its extent immediately before the result.
The [recursive caller](test/collection/slots.dart) keeps both kinds
live at once and reads the first and last byte of each before release.

An executable without imports is a position-independent ELF image with
neither `PT_INTERP` nor a dynamic table. The
[startup sequence](pub/dartc_linux/lib/src/standalone.dart) obtains the
load address by PC-relative addressing. Each pair in `.relative` gives
the byte offsets of a pointer slot and its target from that address.
The entry writes each slot once, including slots in zero-filled storage.
No code page needs a write. With relocatable constants it seals their
mapping read-only before calling Dart and stops on a failed seal. Mapping
the prefix up to the maximum page boundary keeps the entire interval
mapped even on a kernel using smaller pages. With no pointers or no
constants the corresponding work is absent.

With a caller-defined entry, `linkElf` leaves the initial stack intact
and branches to that entry after initialization. It passes a finalizer
or zero in [x0](https://github.com/torvalds/linux/blob/v6.12/arch/arm64/include/asm/elf.h#L142-L147)
or [rdx](https://raw.githubusercontent.com/wiki/hjl-tools/x86-psabi/x86-64-psABI-1.0.pdf#page=34).
The caller controls process exit.

The command entry reads `argc` and the start of `argv` on the initial stack and
calls the program with the platform C calling convention. When the object
specifies an ELF finalizer, the entry runs it once on normal return and
keeps the status in a callee-saved register. It then passes that status to
`exit_group`. Shared libraries keep dynamic tables
for the loading host and have no `DT_NEEDED` entry when closed. A C
caller may bring its own dependencies. A program that opens a library
or looks up arbitrary process symbols still needs a host with dynamic
binding. The current self-hosted compiler is such a mixed program.
[ELF program headers](https://refspecs.linuxbase.org/elf/gabi4+/ch5.pheader.html)
· [Linux process entry](https://man7.org/linux/man-pages/man2/execve.2.html)

For `print(step(args.length, -1))`, the front end identifies the public
`dart:core.print` declaration and uses the same text conversion as string
interpolation. A closed command running in the root zone writes the result
and a line feed to stdout. Code that can install a zone handler requires
zone dispatch. An open caller cannot assume the root zone.

The console sink sends short
lines with one `write` and borrows long strings for `writev`. If stdout would
block, the sink waits for it to become writable and resumes at the first
unwritten byte. When the callers
establish a small upper bound on the UTF-8 length, only that many bytes plus
the newline need stack storage. On Linux the command ignores `SIGPIPE`
when it can write. Kernel results carry the error directly. An interrupted
write retries, a full nonblocking descriptor waits with
[`ppoll`](https://man7.org/linux/man-pages/man2/poll.2.html), and a
closed stdout reader ends that write. Other failures report the numeric
errno on stderr and exit with status 1. A failed diagnostic cannot
recursively report its own failure.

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

### Native calls

The [C caller](test/library/abi/caller.c) calls `math_add(40, 2)` and moves
a `Point` by value. [The Dart caller](test/library/abi/imports.dart) looks up
C functions and passes a pointer back to its owner. Both directions use one
resolved [native signature](pub/dartc_ffi/lib/src/exports.dart). The generated
header describes the same fields and parameter types as the entry.
[`Struct`](src/sdk/std/lib/ffi/struct.dart#L49-L94) and
[`Union`](src/sdk/std/lib/ffi/union.dart#L7-L51) fields view the enclosing
storage. A [pointer](src/sdk/std/lib/ffi/ffi.dart#L40-L45) denotes an
address in C memory. [Indexed Int64 access](src/sdk/std/lib/ffi/ffi.dart#L773-L791)
requires eight-byte alignment. In these examples the C owner keeps the
three cells alive across calls. Neither call transfers ownership.

The [classifier](pub/dartc_ffi/lib/src/convention.dart) lays out arguments
and results for the destination. [AAPCS64 §§5.10.5 and 6.8–6.9](https://github.com/ARM-software/abi-aa/blob/main/aapcs64/aapcs64.rst)
gives homogeneous floating-point aggregates their own registers and uses x8
for an indirect result. [Darwin](https://developer.apple.com/documentation/xcode/writing-arm64-code-for-apple-platforms)
packs spilled scalars and requires the caller to extend narrow integers.
A spilled aggregate occupies whole register lanes, including when its
fields have a smaller alignment.
[System V AMD64 §3.2.3](https://gitlab.com/x86-psABIs/x86-64-ABI/-/blob/master/x86-64-ABI/low-level-sys-info.tex)
merges overlapping fields per eightbyte, rolls back a partially allocated
argument and reserves the first integer argument register for an indirect
result. The [ELF writer](pub/dartc_object/lib/src/elf_object.dart)
requests at least 16-byte alignment for x64 text. This gives the host
linker a consistent starting boundary for the section without padding
each function. For a library, the [ELF layout](pub/dartc_object/lib/elf.dart)
can exchange adjacent complete functions before assigning addresses.
If the second fills the rest of the block and the first fits in a fresh
block, an exchange removes one split unless they have equal length.
The pair occupies the same bytes. All later addresses stay fixed.
Relocations and caller maps are assigned after placement. The [AMD EPYC 7003 optimization guide, §2.6.1](https://lsferreira.net/public/knowledge-base/x86/upos/amd_zen3.pdf#page=20)
describes instruction fetch in aligned 16-byte blocks.

x64 processors also deliver decoded instructions by the 64-byte line. A short
loop that crosses into a second line took twice as long on two generations of
EPYC. The emitter reports each innermost loop of at most one line. A short
function without a loop or a frame counts as one, since it runs within its
caller's. With a branch across two lines such a function made its caller's
loop 18% slower on EPYC 9V74.
[Assembly](pub/dartc_object/lib/src/placement.dart) lets a function wait until
a position keeps its loops whole. It also works out an order that holds back
functions without loops or call maps to fill such a gap, and keeps the order
that pads less. Padding is the last resort. Text with such a loop starts on a line.

For a new target, [NativeTypes](pub/dartc_ffi/lib/src/native_types.dart)
selects the C ABI and the [driver](pub/dartc_driver/lib/src/foreign.dart)
supplies the loader options. The front end and
[lowering](pub/dartc_lowering/lib/src/foreign.dart) share a
[ForeignPrototype](pub/dartc_ir/lib/ssa.dart) with register classes,
strides, stack offsets and indirect storage. Only the ISA's
[RegisterFile](pub/dartc_isa/lib/registers.dart) assigns physical argument
and result registers. The current layouts assume 64-bit pointers and
little-endian words. A target with different widths or byte order must
also supply its layout and lane assembly rules.

Only the C boundary narrows values or splits them across registers. The
two coordinates of `point_move` can stay in registers because the function
reads and replaces complete, nonoverlapping words. Overlapping accesses
and joins use addressable storage. A call's result can reuse a stack slot
on the next iteration once every view of its old contents is dead. A live
view across that call causes a positioned refusal. A separate entry is
needed when Dart also calls a body whose C entry must adapt values or take
the export lock. For instance, the Dart call to `increment` inside `store`
keeps all 64 result bits.

[Argument evaluation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13052-L13057)
and [compound assignment](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16223-L16251)
evaluate the receiver and index once, before the right operand.
[Library lookup and close](src/sdk/std/lib/ffi/dynamic_library.dart#L50-L130)
and native memory operations stay in source order on the caller thread.
Local lookups with literal names are supported in closed executables.
On Linux [glibc 2.34](https://sourceware.org/pipermail/libc-alpha/2021-July/129356.html)
supplies the loader functions in libc. The ELF writer matches unresolved
C function and data references against [the target's ABI lists](pub/dartc_linux/lib/src/providers.dart)
through glibc 2.44. A direct pointer to `signgam` or a call to
[`fmod`](https://man7.org/linux/man-pages/man3/fmod.3.html) needs libm.
So does [`fmaximum`, added in glibc 2.35](https://sourceware.org/pipermail/libc-announce/2022/000033.html).
Only programs that import newer symbols require their newer host ABI.
A symbol available from libc needs no second provider.
Names passed to `dlsym` add no dependency.
A [process handle](https://man7.org/linux/man-pages/man3/dlopen.3.html)
searches the symbols already visible to the process.

[Two opens of one file](src/sdk/std/lib/ffi/dynamic_library.dart#L25-L35)
may share an OS handle. Each bound library has its own frame slot.
Closing it clears the slot for all its aliases before any loader call.
A later lookup through that object fails even if another open keeps the
image resident. Previously returned addresses still depend on the OS.
An exported library cannot depend on the command's loader and error
services. The command reports use of a closed library as a
[StateError](src/sdk/std/lib/core/errors.dart#L607-L619) and a missing
library or symbol as an [ArgumentError](src/sdk/std/lib/core/errors.dart#L146-L163).
These error types are compiler choices. The [first matching clause](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19254-L19286)
handles it. A handler for ArgumentError also covers its subtype
[RangeError](src/sdk/std/lib/core/errors.dart#L241-L242).

A scalar signature alone gives no ownership or thread-affinity guarantee.
[Independent Dart work](test/parallel/foreign.dart) can still run on
workers and join before the native call.

### Code assets

A closed command resolves [native calls](src/sdk/std/lib/ffi/ffi.dart#L2683-L2691)
only after evaluating their arguments. A successful binding keeps its library
alive and publishes its address. [Opening a code asset](src/sdk/std/lib/ffi/dynamic_library.dart#L37-L51)
acquires a separate loader reference. A constant ID needs no index.
For an argument supplied at run time, compare UTF-8 bytes against the
referenced supply names and recheck the last match before a binary search.
A [row](pub/dartc_driver/lib/src/asset_index.dart) holds two offsets
relative to the start of the table. One selects the key. The other selects
the flags, the name passed to the loader and a diagnostic. The process
and bundle choices each need one flag byte only in tables that offer
that kind of supply. Only a failed open reads the diagnostic.

Bundled names in SSA commands start with `@executable_path/./` on macOS or
[`$ORIGIN/`](https://gabi.xinuos.com/elf/08-dynamic.html#substitution-sequences)
on Linux. Passing an already expanded absolute path to
[`dlopen`](https://man7.org/linux/man-pages/man8/ld.so.8.html)
would let the loader interpret an executable directory named `$LIB`
as another substitution. The loader expands the directory once. For
Linux, [placement](pub/dartc_assets/lib/src/supply.dart) also changes
the dollar sign of any such token in a bundled filename to `@`, retaining
the byte length. Both backends and the report use the same name. A
collision between different source names fails before writing. So does a
library whose SONAME is the unexpanded name of another placed one, which
glibc would accept in its place.
Only an uncaught error needs the directory for display. A failed open of an
explicit supply cannot try the process. Only a symbol miss after a
successful open can do that.

dyld also looks for libraries by install name and in the directories of
`DYLD_LIBRARY_PATH`, with the suffixes of `DYLD_IMAGE_SUFFIX`. No install
name has the spelling above. A command with bundled libraries starts in a
[check](pub/dartc_driver/lib/src/search_path.dart) that runs before both
backends. It compares the device and inode of each file those variables
select with the placed one and refuses to start if they differ. Without
the variables it costs two `getenv` calls.

### Native callbacks

The [C caller](test/callbacks/host.c) borrows the address of a
[`NativeCallable`](src/sdk/std/lib/ffi/ffi.dart#L370-L396). A local callback
must run on the creating thread. Its entry checks that thread before it
loads a Dart reference. A Linux command entered directly by the kernel
compares [thread IDs](https://man7.org/linux/man-pages/man2/gettid.2.html).
Two live threads have distinct IDs even without a thread control block.
A command that opens native code has a host-initialized System V thread
pointer in
[TPIDR_EL0](https://github.com/ARM-software/abi-aa/blob/main/sysvabi64/sysvabi64.rst#106aarch64-tls-systemv-design-choices)
or [%fs:0](https://gitlab.com/x86-psABIs/x86-64-ABI/-/blob/master/low-level-sys-info.tex).
Darwin uses `pthread_self` and `pthread_equal`.
A [throw](third_party/language/specification/dartLangSpec.tex#L11747-L11790)
first goes to any matching Dart handler. An exception reaching the native
boundary returns the registered exceptional value.

Calling the local entry on a different thread aborts the process.
The [Linux abort path](pub/dartc_runtime/lib/src/linux.dart) unblocks
only `SIGABRT` on that thread before sending it the signal with
[`tgkill`](https://man7.org/linux/man-pages/man2/tgkill.2.html).
The [host's handler](test/callbacks/host.c) can exit there. If the
handler returns, or if the host ignores the signal, the entry restores
the [default disposition and raises the signal again](https://man7.org/linux/man-pages/man3/abort.3.html).
Exiting with status 134 would be observable as a normal exit. It is a
last resort if signaling fails. The 32 bytes for the action also hold
the eight-byte mask for the earlier unblock. Both the worker and command
stack calculations include the abort frame.

A [listener](src/sdk/std/lib/ffi/ffi.dart#L431-L450) has two entries.
The native sender appends a word and its destination to a FIFO. Darwin
uses 256-byte blocks. Linux maps a private block of 4096 bytes, the
smallest page on either target. Only the queue owns the block. A pointer
in a message can still belong to a different allocator.
An atomic fetch-add gives each sender and owner drain a ticket. Each waits for its turn with an acquire load, appends or detaches,
then publishes the next turn with a release store. A sender keeps its
turn through block allocation. Each participating thread holds at most
one ticket, so two outstanding tickets cannot coincide on wraparound.

The owner holds the condition mutex from the empty check through the
wait. After handing off its turn, the first sender into an empty queue
takes the mutex and signals. This order prevents a missed wakeup while
allowing the owner to take its turn under the mutex. The owner releases
both before invoking Dart. Only the owner waits for messages.
Linux initializes the private mutex and its wait chain to zero. A sender
wakes at most one waiter on that chain. A [local registration](test/callbacks/owner.dart)
without listeners keeps its owner asleep in
[`ppoll`](https://man7.org/linux/man-pages/man2/poll.2.html) with no descriptors.
The [ARM64 entry](pub/dartc_linux/lib/src/start.dart) reads
[`AT_HWCAP`](https://docs.kernel.org/arch/arm64/elf_hwcaps.html) from the initial
stack before calling any host startup code. The ticket operation uses LDADDAL when the kernel advertises
[`HWCAP_ATOMICS`](https://github.com/torvalds/linux/blob/master/arch/arm64/include/uapi/asm/hwcap.h#L32)
and exclusive loads and stores otherwise.

A [single destination](test/callbacks/batch.dart) omits the code address.
After two header words, a block holds 30 payloads on Darwin or 510 on Linux. When only
the command entry and its listener can reach the
scalar captures, the owner can keep updates in registers through a
detached block. The next block sees the values written at its exit.
A pointer in the payload still belongs to the
caller until delivery completes. The [example](test/callbacks/listener.dart)
arranges to free it in the receiving callback. The sender never reads the
Dart heap. A command with only listeners needs no suspended Dart frame
across a C call. Its owner can drain the queue only after returning from C.

[`close`](src/sdk/std/lib/ffi/ffi.dart#L502-L530) removes the keep-alive
contribution once, including inside the callback. With one registration
site, its low flag bit is the entire keep-alive count. The [owner](pub/dartc_runtime/lib/src/callbacks.dart)
keeps the listener environment of the single activation of `main` through
the last drain. Closing a handle cannot clear a context needed by a
detached batch or a sender paused at entry.

The sender's ticket starts the [send](src/sdk/std/lib/isolate/isolate.dart#L895-L899).
An empty drain with no keep-alive hands off its turn and reads the issued
count with acquire ordering. A ticket issued behind that drain makes the owner
drain again. The last unchanged count marks shutdown. Every send observed
by then is delivered, even if its native call has yet to return. A thread
paused before any shared action cannot keep an otherwise finished owner
alive. A caller that needs a final delivery can close from that delivery
as in [the batch example](test/callbacks/batch.dart).

Commands use one static entry per site in `main`. Each listener site
can open only once. A synchronous site clears its root at close and must
close before the next loop iteration. The admitted signatures take a
word-sized integer or pointer and return a word-sized integer or void.
Listeners return void. No writable executable storage is needed.

The [resource caller](test/callbacks/resources.dart) borrows a C release
function for the lifetime of its [native finalizer](src/sdk/std/lib/ffi/native_finalizer.dart#L345-L410).
It detaches one token before explicit release. A second attachment survives
until collection or orderly shutdown. This runtime runs cleanup on the
owner. The public interface permits an arbitrary thread.

### Runtime support

The closure returned by `counter(10)` yields 10 and then 11. A second counter
started at 20 keeps its own state. If lowering places the captured variable on
the heap, it can emit a call to an allocation helper in `dartc_runtime`.
The language requires the closure to observe its captured variable. The choice
of storage belongs to the compiler. [Dart specification, function closurization](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13694-L13701)

### Heap and collection

A reference can remain live in the caller while another function allocates,
updates an alias or calls C. The caller and callee use the same
[layout](pub/dartc_runtime/lib/src/layout.dart) and pass the same pointer.
[HeapPlan](pub/dartc_runtime/lib/src/heap.dart) selects the descriptors and
services that reachable code needs. A program with no managed storage
requires no collector, heap state or root map.

A collecting call publishes live references at their final frame offsets.
The [frame table](pub/dartc_runtime/lib/src/frames.dart) indexes those
locations by the return address after branch relaxation. The collector
walks the frames and visits globals and registered native roots too.
An older object that acquires a young reference enters the remembered set
through the [store barrier](pub/dartc_runtime/lib/src/barrier.dart).

A [captured](pub/dartc_frontend/lib/src/closures.dart) general variable
shares one field with all readers and writers of the binding. Its context
has a descriptor for the traced slots. A raw integer, boolean or double in
a scalar slot is never a root. A general slot is a candidate even when its
current contents are immediate. The [arena test](pub/dartc_runtime/lib/src/access.dart)
rotates the unsigned byte distance by three before comparing word indices.
This excludes immediates, null and immutable data outside the arena before
any header read. [Root fixtures](test/values/roots.dart) retain an object
through just a field, a capture, a preserved register or stack slots.

A [loop](pub/dartc_lowering/lib/src/young.dart) with one reservation on
every trip and no intervening calls or external reference stores can
keep the cursor in a block parameter. A library store with no layout
evidence ends that optimization. Every exit must precede the bump.
Only the refill and the exit need the current cursor published. A refill
may return an older hole, so its continuation reloads the actual cursor
from the allocator. Forced collection disables reuse. A possible heap
access, exception or unclassified value keeps the call on its owner.

The [collector](pub/dartc_runtime/lib/src/collector.dart) traces without
moving live objects. The [allocator](pub/dartc_runtime/lib/src/spans.dart)
indexes free ranges and splits a selected range at the end of the grant.
Private objects can stay in a frame when their lifetime and all borrowed
references fit within that frame. Native workers receive only independent
scalar work. The owner retains the managed references until the join.

[Weak references and attachments](pub/dartc_runtime/lib/src/lifetime.dart)
have explicit edge kinds. A reachable key can make its associated value
reachable, so marking continues until no new keys are found. Unreachable
weak targets can then be cleared. Detach cancels matching registrations.
Dart callbacks are discretionary. Native resource ownership must account
for both collection and shutdown.

An object, static or shared library can allocate in its exported Dart bodies.
C passes scalars, native addresses and by-value aggregates. It holds no
Dart reference the collector must find. The collector walks
Dart frames from the allocation outwards. A return address outside the
frame table ends this segment. In an image with reentrant native exits,
every Dart frame keeps roots live across collecting calls in its own
slots. Just before calling C the caller [publishes](pub/dartc_runtime/lib/src/callbacks.dart)
its frame pointer and the return PC of that publication. This identifies
the map of the suspended frame without changing the native call's
argument or result convention. The collector resumes there without
interpreting any C frame. Returning from C restores the preceding link. Each
library has one heap and one export mutex, however many threads call it.
Two libraries linked into one host keep separate heaps that share no
objects, and their memory adds up. The export mutex orders every entry, so
one thread at a time owns the heap, and a worker started inside an export
receives only scalar work. For [nested entries](test/library/reentry.c)
the lock is recursive on the owning thread. On Linux the outermost
acquisition publishes the owner's thread ID. Only the owner can increment
or decrement the depth of nested entries. Its last release clears the ID
before unlocking. An independent call that waits for the same thread's
outer return would deadlock, so these libraries also check the owner on
entry to otherwise independent exports that require serialization.
Native handles that keep
objects alive across calls belong to [#271](https://github.com/medz/dartc/issues/271).

An export that allocates keeps nothing it made once it returns to C,
unless it stores an argument. On return it puts the young cursor back where
the call found it, unless a refill replaced the grant meanwhile, so the next
call reuses the same memory. A body that no Dart code calls takes the lock
and rewinds itself, and C enters it in one frame. Any other export keeps an
adapter that does the same around a call to its body.

The first allocation maps the heap, so nothing runs when the image is
loaded. Unloading the image, or ending the process, unmaps it. An ELF image
runs the release from `.fini_array` in an object and from `DT_FINI` in a
shared library. Mach-O has no entry that runs at unload, so the first
mapping registers the release with `atexit`, which Darwin runs when the
image holding the function is unloaded. The release takes the export lock only if it is
free: an export still running keeps the heap, and a release that takes the
lock keeps it, so no later entry reaches unmapped memory. At exit, glibc
runs a library's finalizers after every handler the host registered with
`atexit`. Darwin runs all of them in reverse order of registration, so a host
handler registered before the library's first allocation runs after the
release. If C calls `exit` from an export, the chain of suspended frames
keeps the heap alive even when the exit handler takes the recursive lock
on the owning thread. Once released, the heap stays inaccessible. A later
call that needs the lock blocks on an ordinary mutex or aborts on finding
the released state under the recursive mutex.
[ELF finalization](https://refspecs.linuxbase.org/elf/gabi4+/ch5.dynamic.html#init_fini) · [Darwin `atexit` on unload](https://github.com/apple-oss-distributions/Libc/blob/main/stdlib/FreeBSD/atexit.c)

dartc's Mach-O layout starts the heap state on a page, so its executables
address it with a single ADRP. A host linker places library data anywhere.
Library code names the low twelve bits of each access in its relocation,
which costs no instruction.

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

An intervening mapping or failed query selects the ordered intervals
in [`/proc/self/maps`](https://docs.kernel.org/filesystems/proc.html).
The reader carries partially parsed endpoints across reads, skips the
rest of each line and stops at the interval containing the frame. It
rounds the soft limit down to whole target pages and never uses space
below the end of the preceding mapping. An unlimited limit still respects
that mapping. Failure to establish a bound stops startup. The main stack
bound does not apply to C callers or workers. The driver includes no map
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
ordered transfer. On Linux the [copy](pub/dartc_linux/lib/src/memory.dart)
runs backwards when the destination starts strictly inside the source.
It reads both ends first and writes them last, and reads each aligned
group between them completely before writing it. `rep movsb` is not used:
some x64 processors copy several times slower with it between addresses
that differ in alignment.
External buffers stay on the calling thread. The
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
and joins them before reusing the pool. A closed Linux command joins on
return and on command failure. A hosted Linux command registers cleanup
with `DT_FINI` so a host exit that bypasses the entry's return also joins.
Darwin uses an exit handler. A C entry uses a scoped pool and joins before
returning to its host. An image with no selected work needs no pool.

On Linux the [owner](pub/dartc_runtime/lib/src/linux_workers.dart) maps
a guard and a writable stack for each helper. It blocks signals across
[`clone`](https://man7.org/linux/man-pages/man2/clone.2.html), restores
its original mask on either outcome and admits the helper only on success.
The child inherits the blocked mask. It uses no host TLS or user callback
and exits only its own thread. The parent and child TID pointers name the
same word. The owner waits for the kernel to clear it with a shared futex
before unmapping the stack.

The [pool lock](pub/dartc_runtime/lib/src/linux.dart) uses zero for free,
one for held and two for a required wake on release. A slow acquisition
leaves the wake obligation in place for other contenders. Waiters enqueue
one-shot words under this lock, release it and wait with a private
[`futex`](https://man7.org/linux/man-pages/man2/futex.2.html). A notifier
removes each selected word and marks it ready while holding the same lock.
A waiter retests after reacquiring, including after a signal or a wake
before sleep. Its stack record stays live until removal.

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

[Measurements and coverage](bench/parallel.md)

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
4. [Mixed calls](https://github.com/medz/dartc/issues/365) select each
   supported function independently. `FunctionTable._translateDeclared`
   asks the driver for an entry. `_forward` registers the referenced
   bindings, created classes and imports. `GlobalTable` still builds
   accessors for other owners, including late bindings. Unsupported
   bodies still need the existing translator. Retire each remaining
   construct when all its callers are covered.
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
adapter or a second implementation. The
[code rules](test/code_rules_test.dart) record the files and lines left.
Retire `src/` when the compiler refactor is complete and the
upstream standard-library copy has moved to `std/`. [Migration roadmap](https://github.com/medz/dartc/issues/244)
