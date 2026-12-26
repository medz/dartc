# dartc architecture

dartc is an independent ahead-of-time compiler written in Dart. It compiles Dart
programs to native executables, object files, static libraries and shared libraries.

```text
dartc                                   command and public API
  ▼
dartc_command                           read the request, run build hooks (dartc_hooks)
  ▼
dartc_sources                           find the program and its libraries
  │                                     (dartc_libraries), report its errors
  ├─ dartc_syntax                       source → syntax trees
  ├─ dartc_analysis                     syntax trees → declarations, types, typed bodies
  ▼
dartc_driver                            choose what to compile, for which target
  ├─ dartc_frontend                     typed bodies → MIR, one function at a time
  ├─ dartc_optimize                     MIR → MIR, over the program and in each function
  ├─ dartc_lowering                     MIR → LIR, with the calls that it needs
  ├─ dartc_runtime                      LIR of the collector, the threads and the like
  ├─ dartc_aarch64 / dartc_x86_64       LIR → machine code, through dartc_isa
  ▼
dartc_object                            sections, symbols and relocations
  ├─ encode them, archive them          object file / static library
  └─ dartc_linker with dartc_macos,     executable / shared library
     dartc_linux or dartc_windows
```

`dartc_ir` holds both representations. `dartc_ffi` describes the types of C
and how each system passes them. `dartc_assets` finds the libraries
of C that a program names.

Start with a Dart program and what its caller can observe. For language semantics,
use `specification/dartLangSpec.tex` and the feature specifications in `accepted/`
that apply to the [language version](pub/dartc_sources/lib/src/standard.dart)
of dartc. For library calls, use the public API contract. For
native calls, use the applicable C header and target ABI. SDK output and notes
about its VM or AOT compiler describe that implementation. [Pinned language sources](third_party/language)

## Repository layout

The root is an unpublished Pub workspace. Its `pubspec.yaml` lists the
members, and each package declares its own dependencies. In this layout,
`pub/dartc/` owns the `dartc` command and the public `package:dartc/` imports.

| Directory | Responsibility |
| --- | --- |
| `pub/dartc/` | Published CLI, compiler API, interop declarations and bundled compiler libraries. |
| `pub/dartc_*/` | Internal Dart packages developed for dartc. Their boundaries follow the compilation features and public interfaces they provide. |
| `pub/tls/` | TLS in Dart alone, for any Dart program. It depends on nothing else here. |
| `third_party/` | Third-party checkouts. The `language/` submodule pins the Dart language specification and adopted feature specifications; `co19/` pins the official conformance suite. |
| `tool/` | Workspace commands: building dartc, packaging releases, telling what a built file holds, running the tests of the Dart SDK and generating library data. |
| `fuzz/` | A workspace package that runs generated programs through dartc and the official `dart`. A difference raises a question that the specification answers. |
| `bench/` | A workspace package that compares executable size, peak RSS and run time for fixed applications and small programs built by dartc and the Dart SDK. |
| `test/` | co19, programs that record decisions and regressions, and tests of the command and C callers. |

dartc follows a version of the language, not a release of the Dart SDK.
`StandardLibraries.language` in `dartc_sources` is the only place that names
it. The `dart:` libraries are written for dartc. The files in
[`interface`](pub/dartc_libraries/interface) list every public declaration that
they promise to programs, and a test compares the libraries with them. In
`pub/dartc_libraries`, `dart run test/interface.dart` writes them again after a
change that is meant, so that the diff shows what programs gain or lose. With
the directory of a Dart SDK it prints what that one declares otherwise, for
deciding which new declarations to take. What a declaration means is in the
public documentation of the Dart API. Citations link to one commit of
`dart-lang/sdk` only because lines move. The Dart SDK that builds a checkout
and runs its tests is a tool.

## Compilation pipeline

The front end constructs dartc's first executable representation directly from
the typed bodies. Both the mid-level IR (MIR) and low-level IR (LIR) are in
static single assignment (SSA) form. MIR expresses operations on Dart values.
LIR makes their machine representations, control flow and calls explicit.

| Package | Responsibility |
| --- | --- |
| `dartc` | Provides the CLI, public compiler API and interop declarations. Both hand their requests to the compiler library, which `dartc_command` answers. |
| `dartc_command` | Reads command lines and the requests of `package:dartc`, and builds what they ask for. `tool/build.dart` makes the standalone compiler and its shared library of it. |
| `dartc_driver` | Selects the target and output kind, schedules compilation from the program's entry points and passes the ordered fragments to the selected writer or linker. |
| `dartc_sources` | Finds the sources of a program: its packages and the `dart:` libraries, which come from `dartc_libraries`. It has them read and checked, and reports every static error at its place. A standalone compiler keeps in the [cache of the user](#checked-packages) which packages have none. |
| `dartc_syntax` | Reads Dart source into flat trees, whose nodes are numbers and whose columns the garbage collector does not follow. It keeps to the grammar and stops at the first place that breaks it. |
| `dartc_analysis` | Tells what the names and types of a program mean: its libraries, what they declare, the types of that, and of [each body](pub/dartc_analysis/lib/src/typed_body.dart) the types and meanings of its expressions. It evaluates constants and finds the static errors. Types, names and declarations are numbers, and each type has one. |
| `dartc_frontend` | Translates typed bodies to the MIR of functions. Its [model](pub/dartc_frontend/lib/src/model/model.dart) gives each declaration and type of the tables one object while the translation needs it. It hands over the MIR of all functions and the [facts of the whole program](pub/dartc_ir/lib/program.dart), which refer to nothing of the source, so the analysis can end. |
| `dartc_ir` | Owns the two SSA models. `mir.dart` defines Dart operations and `lir.dart` low-level ones. The front end writes MIR through a [MirWriter](pub/dartc_ir/lib/src/writer.dart). Each operation states its inputs, result and [effects](pub/dartc_ir/lib/src/operation.dart), and each MIR family has its own file here and in `dartc_lowering`. `PackedForms` turns a finished MIR function into bytes and back. The front end packs each one when it is built, and nothing opens them before all that it knows of the sources is gone. |
| `dartc_optimize` | Rewrites SSA MIR at two scopes. A library pass can use visible callee bodies across functions. Local passes optimize a single function. Both are optional and preserve observable results, effects and exceptions. |
| `dartc_lowering` | Translates MIR into LIR on every build. It chooses value representations for the target and makes required checks, memory accesses, calls and runtime dependencies explicit. |

The optimizer imports `package:dartc_ir/mir.dart`. Instruction selection imports
`package:dartc_ir/lir.dart`. Lowering imports both and consults the target.
The two libraries share declaration identifiers and source locations, so a call
can refer to the same function on either side of lowering. Each level has its
own instructions and SSA value types.

### Target, runtime and artifact packages

| Package | Responsibility |
| --- | --- |
| `dartc_isa` | Defines the interface that native backends implement for instruction selection and encoding. It describes register classes and aliases, operand constraints, and the registers an instruction reads or writes, including implicit operands. |
| `dartc_assets` | Decides where executables find the code assets they reference: reads `--asset` supplies, checks each library against the target, and places it in `lib/` beside the executable for [native lookup](#code-assets). |
| `dartc_hooks` | Runs the build hooks of the packages a program reaches, by the protocol that `package:hooks` documents, without that package: reads the configuration of the workspace, finds them through pub's package config and graph, has dartc compile them for this machine to one program, since they share most of their packages, runs each in dependency order with metadata passed on, keeps the program and the outputs while their compiler, sources, inputs and dependencies stay the same, and gives their code assets to `dartc_assets` as supplies. |
| `dartc_libraries` | Holds the `dart:` libraries in Dart, each at `lib/x/x.dart`. What they need from the machine goes through `lib/primitives.dart`, whose operations the front end builds in place. `lib/event_loop.dart` runs microtasks, timers and events, and only a program that schedules one holds it. System calls are in `lib/system`, DEFLATE with its formats in `lib/compression`, the watch for changes of files in `lib/changes`, and TLS, which is the library of the system, in `lib/tls`. The [interface test](pub/dartc_libraries/test/interface_test.dart) compares their public declarations with `interface/`. |
| `dartc_ffi` | Describes the types and signatures of C, and where each ABI passes values of them. The front end says which ones the declarations of a program have, and writes C headers from those. |
| `dartc_runtime` | Supplies target-program code and data for operations that need a runtime helper. Each helper identifies its dependencies. `console.dart` writes lines to the console, and `search_path.dart` guards the libraries beside a macOS command. |
| `dartc_digest` | Computes the SHA-256 digests that name and identify what dartc writes: build IDs, the pages that a macOS signature covers, the files of a release and those of the [cache](#outlines-of-the-dart-libraries). |
| `dartc_object` | Collects native fragments into aligned sections, symbols and relocations. It writes relocatable Mach-O, ELF or COFF objects and packages object members into static archives in the format selected by the platform. |
| `dartc_linker` | Gives the sections of an image the addresses that its platform chooses, resolves the symbols in them and applies the relocations of each ISA. The platform packages write the images. |

### Target implementations

A native target pairs an instruction set architecture (ISA) with a platform.
The driver supplies their implementations to code generation. Each instruction
set implements [Isa](pub/dartc_isa/lib/dartc_isa.dart), and the driver has
[one table](pub/dartc_driver/lib/src/output.dart) that gives a target its own.
Each platform implements [Platform](pub/dartc_linker/lib/dartc_linker.dart),
which links commands and shared libraries, writes objects and archives and
signs modules, and the driver has a table for it too. A platform whose
programs link no C library also implements
[SystemServices](pub/dartc_runtime/lib/src/system.dart): the bodies, in LIR, of
what the runtime asks of a system by the names of a C library. Linux has them
in [dartc_linux](pub/dartc_linux/lib/services.dart) and Windows in
[dartc_windows](pub/dartc_windows/lib/services.dart). The driver has a third
table for these.

A new instruction set implements `Isa` and gets a line in the table. So does
a new platform with `Platform`, and with `SystemServices` if it has no C
library. Three things besides are not behind an interface, and a new target
adds its case to each:

- `Target` in [the public API](pub/dartc/lib/src/api/target.dart) names it.
- `Host` in [dartc_runtime](pub/dartc_runtime/lib/src/threads.dart) tells whose
  services a program uses. The functions of the runtime that the systems share
  choose by it where they differ, and the driver by the kernel and the
  architecture of the target where it asks for those functions.
- A platform writes the code that no function in LIR is, such as the start of
  a command, with the assembler of each instruction set that it runs on.
Every platform uses `dartc_aarch64` on ARM64 and `dartc_x86_64` on x64.
[Output selection](pub/dartc_driver/lib/src/output.dart) chooses Mach-O for the
systems of Apple, ELF for Linux and Android and PE for Windows. The ISA and
platform contracts together determine argument locations, reserved
registers, stack alignment and final image layout.

| Package | Responsibility |
| --- | --- |
| `dartc_aarch64` | Selects AArch64 instructions, describes register constraints and emits machine code with relocation requests. |
| `dartc_x86_64` | Selects x86-64 instructions and addressing modes, describes register constraints and emits machine code with relocation requests. |
| `dartc_macos` | Applies the Darwin ABI, selects Mach-O for objects and writes Mach-O executables and dynamic libraries. |
| `dartc_linux` | Applies the Linux ABI and selects ELF for objects and final images. |
| `dartc_windows` | Applies the Windows ABI, selects COFF for objects and writes PE executables and DLLs. [PE/COFF format](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format) |

The targets are macOS ARM64, macOS x64, Linux ARM64, Linux x64, Windows ARM64, Windows x64,
iOS on ARM64 devices and simulators, and Android on ARM64 and x64. [Supported platforms](README.md#supported-platforms)

iOS takes objects and static libraries, which the build of an app links and
signs. It shares the code and the services of macOS ARM64. Its files name the
platform, a device or a simulator, and Apple's linker refuses to mix them.
[Library kinds](pub/dartc/lib/src/api/target.dart) ·
[Mobile test](test/mobile_test.dart)

Android takes libraries of every kind. It shares the code and the kernel of
Linux, so a library imports nothing unless it opens others. The
[C library](pub/dartc_linux/lib/src/providers.dart) names its files and the
largest page, 16 KiB. What an app may not ask of the kernel or finds in no file,
[dart:system](pub/dartc_libraries/lib/system/system.dart) asks of Android's own
libraries: the names of hosts, the interfaces, the time zone and the variables
that the system sets after the start.

Windows gives programs its public API alone, whose numbers for the kernel are
nobody's contract. The [providers](pub/dartc_windows/lib/src/providers.dart)
name the library of each function. None is a C runtime. Only a search of the
process for a name that no module has loads
[ucrtbase.dll](pub/dartc_windows/lib/src/services/libraries.dart), as `dart`
finds `malloc` there. [What waits](pub/dartc_libraries/lib/system/windows_waits.dart)
reports to one completion port for each isolate. Another thread can report when
that is closed and its handle leads to the port of another isolate, so each
report has a number that no two ports share. Sockets report through
`ProcessSocketNotifications`, which came with Windows 11 and Windows Server
2022. A shared library gets an import library beside it, which
[callers in C](test/library_test.dart) link. The compiler
[compiles itself](test/windows_test.dart) there.

On ARM64, X18 leads to the block of the thread. A function that takes variable
arguments gets all of them in words, so its doubles use no register for
doubles. [ARM64 ABI of Windows](https://learn.microsoft.com/en-us/cpp/build/arm64-windows-abi-conventions)

An image for macOS x64 uses pages of
4 KiB, for its segments and its signature. Darwin's x64 functions that give
64-bit inode numbers have names of their own, such as `stat$INODE64`.
[Mach-O machines](pub/dartc_object/lib/src/macho.dart)

## Reading a program

[`Program.load`](pub/dartc_sources/lib/src/program.dart) reads all libraries
that a program reaches, with their bodies. What it knows of them is in
[tables](pub/dartc_analysis/lib/src/program.dart) of numbers: a name, a type and
a declaration are each a number, and what belongs to one is in typed arrays at
that index. Two types are the same if their numbers are, and the garbage
collector has nothing to follow in a table.

- A [tree](pub/dartc_syntax/lib/src/tree.dart) keeps where each node starts, so
  there are no tokens and no comments. A line and a column are counted when an
  error needs them.
- Only the headers of declarations have their types from the start. The type of
  a variable without one, and those in a body, are found out when something asks
  for them. [Inference](pub/dartc_analysis/lib/src/inference.dart) goes through
  a body once and packs what it finds into one
  [typed body](pub/dartc_analysis/lib/src/typed_body.dart), from which every
  instance of the function is translated.
- What the compiler builds must not depend on what is found out first. The
  numbers of types do, so nothing orders by them.
  [Test](pub/dartc_driver/test/reading_test.dart)

## Checked packages

Most programs use a small part of their packages, but an error in a function
that nothing calls must still refuse the program. So
[`Program.load`](pub/dartc_sources/lib/src/program.dart) looks for the errors in
all of a package first, and records in the
[cache](pub/dartc_sources/lib/src/cache.dart) that there were none.

- The record names the compiler, by a digest of the sources of every package it
  is built from, and each library that the program reaches in the package, with
  a digest of its text and of all that it imports. Any change below it makes
  another name, and the package is checked again.
- Its name is the SHA-256 digest and the length of its bytes, and what is read
  must have both. So a damaged or foreign file is never used, and compilers with
  other libraries share the directory.
- A file is written beside its place and then renamed. Whatever the system
  refuses only costs the time to check. Writing also drops the files that
  nothing has read for a month.
- The package that the program belongs to is always checked, and so is every
  package if there is no cache.

## Native acceptance

Start with the complete Dart program or the real caller of a library. Define
what it must observe from the pinned language rules, public declarations and
target ABI. Identify the implementation choices these leave open. Design from
that contract and the capabilities already there.

The CLI and [the Dart API](pub/dartc/lib/compiler.dart) build for this machine
unless [CompileOptions](pub/dartc/lib/src/api/options.dart) or `--target` names
another one. Check the format and the architecture of the output. [Released
packages](pub/dartc/test/distribution_test.dart) do so with and without a target.

Deliver a shared capability together on **macOS ARM64, Linux ARM64 and Linux
x64**. A platform-specific contract needs the hosts where it applies, including
both Linux architectures for Linux functionality and both operating systems for
shared AArch64 code. Add a new target to the same checks when introducing it.

CI runs the quick checks of a pull request: the rules of the code and the tests
that build nothing for the machine. It runs the rest for a pull request labelled
`ci:full` and for a batch, a `ci/batch-*` branch that holds several pull requests
to be tested once and then merged. What runs where, and which changes run
nothing, is listed in [the workflow](.github/workflows/ci.yml). A tree that
passed in full is not tested again on `main`, beyond the gate. A release branch is
held to what changed since the last release, and every host runs every suite
once a day and for a run started by hand on any other branch.

CI compiles on Linux what most suites run on macOS and Windows, so those hosts
spend their time running. Their own compiler is still held to the tests of the
command and of assets, and to every build that was not kept. See
[test/support/compile.dart](test/support/compile.dart).

| Claim | Evidence on each host |
| --- | --- |
| Executable | Build and run it. Check the target, output and exit status. |
| Object, static archive or shared library | Link or load an independent caller with the generated header and call every export. |

Cross-generation checks bytes. Emulation checks behavior. A skipped
fixture or an uncalled symbol cannot establish native execution.
Keep these cases separate in the report. The [command](test/command_test.dart)
and [library](test/library_test.dart) tests exercise the two contracts.

Be faster than the Dart SDK on each host, with no loss of size or memory.
Where dartc is slower, find out why. Equivalent optimized C is a reference, and
the gaps to it are recorded.

Deliver [native parallelism](#native-parallelism) with
each capability. Demonstrate actual overlap on eligible work, a required
serial case and the cost including startup and join.

## From a Dart function to machine code

In `step`, the typed body gives `x` and `y` the Dart type `int`.

```dart
int step(int x, int y) {
  final z = x + y;
  return z < 0 ? y : z;
}
```

As the front end goes through the body, an assignment to an ordinary local defines
an SSA value. Branches pass values to successor blocks as arguments. Here the
parameter of `done` carries the selected value. A loop header can declare its
parameters before the front end fills in the arguments on the back edge.

The skipped edge of a [logical expression](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16372-L16391)
passes the old binding. If the right operand always throws, that edge
alone supplies the result, false for `&&` and true for `||`.
Each throw passes the bindings at that point to its handler. If checking
the right operand of an assignment throws, the previous binding survives.
Only a variable that a closure shares and something writes later lives in a box.

A throw inside a try statement of the same body is a jump to the first
[clause that accepts it](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19264-L19286).
Clauses test an object only if its class is not known there. All ways out of a
statement with a `finally` block, whether normal, by a throw or by a jump, meet
in one copy of that block. A word selects how each goes on.

For a declaration-style `for` loop, the parameters carry the uncaptured
locals written in the statement. Fallthrough and an unlabelled `continue`
pass their current values to the update. An update that throws has no
back edge. The loop can still exit at its test. The next test uses fresh values
([For loop, lines 18471–18530](third_party/language/specification/dartLangSpec.tex#L18471)).
A counter that a closure shares gets a new box before the update.
Each back edge returns to a dominating header. An argument
known only on initial entry cannot fold the test on the next iteration.
In contrast, a binding known to have completed before the first test
stays bound on every later trip through the same header.

After inlining, a counted loop can have just one scalar update of the
form `a*x + b*i + c`, with `i` advancing by one. For constant signed bounds
and a positive representable trip count, compose these updates by squaring.
A segment of length `n` supplies `i+n` to the next segment. Each composition
uses the wrapping arithmetic of [int](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/int.dart#L9).
If the update ends in a low-bit mask, all operations preserve that low
prefix. Reapply the mask on exit. The test and step may contain no other
effects. The pass retains the final counter and requires that replacing
the step need no more definitions than it removes. The rewritten exit
can leave an unused comparison. Follow the inputs of retained operations
and transfers back through tests and literals. Each visited definition
leaves the candidate table once. Drop only those still in it.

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
caller with MIR optimization enabled and disabled.

[Short circuit evaluation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16351-L16399)
sends only one exit of the left operand to the right operand. A condition
branches directly. A value use joins the true and false constants. A
[left shift](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/int.dart#L142-L159) takes the error edge
for negative counts and returns zero at or beyond the width of the
[64-bit word](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/int.dart#L9-L11). Neither target can use
a masked machine count alone.

[Interpolation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9723-L9776)
evaluates expressions in source order. When all are unboxed integers,
their [decimal conversions](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/int.dart#L391-L396) have
no user effects. A borrowed UTF-8 view in the caller's frame needs room for
the literal bytes, at most 20 bytes per integer and a single length word.
Formatting from the end lets each temporary length word be overwritten
by the preceding segment.

The driver follows the resolved call edges from the Dart entry or C
exports before any optional optimization. Functions pass unboxed words in
the C calling convention. AArch64 uses AAPCS64. x64 uses System V AMD64,
with six integer and eight floating-point argument registers. A record is
passed as its fields. Its lanes come back in the argument registers on
AArch64 and in seven integer and eight floating-point registers on x64, two
of each as in C. Arguments and results that find no register use words that
the caller keeps at the bottom of its frame. The callee takes an argument
from there into a register or a slot of its own, so its stack map covers a
reference that nothing else holds. The C headers come from `dartc_ffi`.

A command starts with its entry, a library with its C exports. Each
requested specialization is one body, so the output holds only what those
roots reach. Nothing outside the image can call another body,
read its class tags or store into its objects.

The CLI, Dart API and build hooks build alike. A program or library that is
not supported completely is refused with the position of what is missing.

A program evaluates [arguments in source order](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13052-L13057)
before [binding names and filling defaults](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13330-L13368).
For example, `work` in [calls.dart](test/language/calls.dart) evaluates
`low` before `high`, calls `relay` and then reads a binding that `relay`
just changed. Dispatch selects the method on the actual receiver. A
[body](pub/dartc_frontend/lib/dartc_frontend.dart) is keyed by the resolved
declaration and the representations of its arguments. The receiver
precedes the parameters in declaration order. What a body knows of an object
holds for all that calls pass there: null or not, and at most a few classes,
or else those of the parameter's type. A call that passes another class widens
that and has the body built again. This only happens finitely often, since
facts only widen, and calls never add a copy of the body for a class.

A member gets a body once the program makes an object that can be its receiver.
A call can name a member of any class that has the type of its receiver, also
of one that nothing makes. That one asks for no other function, and all it has
is [Unreachable](pub/dartc_ir/lib/src/transfers.dart), at which the program
stops. So whatever makes objects tells
[create](pub/dartc_frontend/lib/src/object_classes.dart), and a compiler with
asserts on checks that for each object and constant of the program.

The static type of a value decides its
[lanes](pub/dartc_frontend/lib/src/representation.dart). An `int`, `bool` or
`double` is one scalar. A `num` or a nullable number is two, first which of
null, an int and a double it is, then its bits. A record has the lanes of its
fields. A string, a list, an instance or a function is one reference, or zero
for null, and `Object` or `dynamic` is one general word. Each expression is
translated once, to a value that names its representation, and only
[conversions](pub/dartc_frontend/lib/src/conversions.dart) change one into
another. An
opaque argument can be returned or forwarded without inspecting its
representation. A local specialization can still use more precise types.
A [return expression](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12713-L12727) is observable
[even through a void result](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22873-L22880) when a caller casts it,
so a command returns it as a general value.

A new object [stays in the frame](pub/dartc_lowering/lib/src/placement.dart) of
the function that makes it if nothing can reach it after that returns. The
references that it holds are roots at each collecting call that follows. A
closure passed to a loop over a list and the variables that it shares so need
no heap.

An allocation with a fixed one- or two-word payload can use the
[shared cursor](pub/dartc_runtime/lib/src/heap.dart) at the call site.
The header and any unwritten payload are initialized before the result
escapes. A word needs no clearing only if a consecutive full-word store
through the result or its copy initializes it before any other operation.
When the run is full, the original call still has both arguments, its
live roots and its return address in the final frame table. Forced
collection always takes that call, including the first allocation.

A foreign call can change observable state. It ends a parallel group and
executes on the caller thread.

A closed library can also export `double root(double x) => sqrt(x)`.
The front end recognizes the resolved `dart:math.sqrt` declaration and makes
the conversion of a known integer argument explicit in MIR. Scalar signatures
travel with function bodies and calls, so the allocator can pass a double in
an FP register and preserve a live double across another call. The AArch64
`root` object contains just `fsqrt d0, d0` and `ret`.

The other [elementary functions](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/math/math.dart#L136)
and floating [remainders](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/num.dart#L126) are
[library code](pub/dartc_libraries/lib/math), so a program has no system
math library dependency. They add a product to a term where either rounding
will do, and take the exact error of a product where they need it. Large
angles use just the digits of 2/π that can affect the quadrant and reduced
angle. [C boundary cases](test/library/numbers.c)

ARM64 has instructions for both. An x64 function with such products has
[two bodies](pub/dartc_x86_64/lib/src/products.dart), one with FMA and one for
every processor. Each call goes to the one that the processor can run, which is
found out once. Other functions have one body.

The [driver](pub/dartc_driver/lib/src/codegen.dart) optimizes reachable
MIR before [selecting native work](#native-parallelism). Then it no longer needs
to see all functions at once, so in a large program several isolates share their
[emission](pub/dartc_driver/lib/src/emission.dart). A function goes there
[packed](pub/dartc_ir/lib/src/packed.dart) into a few bytes for each operation,
with no more than the names that it refers to, and its fragments come back as
soon as they are done. They are put in declaration order, so the program is the
same with any number of isolates. The tables of the program and mutable
compiler state stay with their owner. [C callers](test/library_test.dart)

Functions are [optimized](pub/dartc_driver/lib/src/optimizing.dart) by levels,
each after those that it calls. All of a level take in others before any of it
changes, and are finished in one order. The isolate of the compiler inlines,
since that needs the whole program. What a function tells alone it can leave to other
isolates, which know nothing of the program and take little memory.

MIR records a local integer-field literal after evaluating its fields in source
order. A projection can read that literal directly or through its final local
binding. In `(f(), g()).$1`, both calls stay in order and a projection reads the
value from `f()`. The optimizer substitutes that field value for the projection.
With optimization disabled, lowering copies the selected field. Neither mode
allocates the record. [Record evaluation and field getters](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L657-L680)

A function or class is built once for each
[representation](pub/dartc_frontend/lib/src/representation.dart) of its type arguments.
A `Box<int>` holds a raw word, and all types whose values are references share
one body and one class. So a function that calls itself at ever larger types is
finite. Only objects of its own representation run the code of a class, so it
reads their fields without asking for their class. The members of a mixin are built for each class that the source applies
it to with other arguments, as if they were declared there, so a typed list
reads its own elements without asking which list it is. Where reachable code asks what such a type is, the
[objects](pub/dartc_frontend/lib/src/reified.dart) hold it and calls pass it as
a word more. A program that never asks has none of these words. The word is the
address of a type, and equal types have the same address where the compiler
knows them. Types that a program makes mostly have too: each isolate finds the
last ones by their hash codes before it makes another, so the many objects of
one type share it. A test compares the addresses before it calls the
[subtype relation](pub/dartc_libraries/lib/core/type.dart), and tests only what
the static type leaves open. A
[constructor](pub/dartc_frontend/lib/src/constructors.dart) evaluates every
initializer, of its superclasses too, before it makes the object. A collection
never sees part of one, and storing the fields needs no barrier. Then the
bodies run on the object, that of the superclass first. An object that no
other owner can reach stays in its caller's frame. Construction supplies concrete
receiver classes, conditional expressions join them, and a call carries them to its
callee. A single implementation is called directly. Multiple implementations
use a class-tag branch after evaluating the receiver and arguments. Where
the static type admits generic classes, only the end tells which of them the
program creates. The branch is then a function of its own, built when that is
known. Where [inlining](pub/dartc_optimize/lib/src/chosen.dart) shows the
class of a receiver, the call goes to the implementation instead. A small loop
over a list from before it has [a copy](pub/dartc_optimize/lib/src/divided.dart)
for the class that most lists have, to which one test leads. The branch converts results to what the caller expects and checks a covariant
argument against the types of the object. The check runs after the arguments and
before the body, so a refused write changes nothing. It is left out only where
the argument has the type for every type argument that a receiver in the
[whole program](pub/dartc_frontend/lib/src/covariance.dart) has. Code that
relies on this is built again if an object turns up that denies it.
Such a check never fails, and no other moves, so the first failure stays where
it was. A receiver of any kind takes such a
[function](pub/dartc_frontend/lib/src/families.dart) too, which does for each
kind what code that knows it does. What a class has no code for goes to its
`noSuchMethod` with the selector, the argument names and the values. A
[type as a value](pub/dartc_frontend/lib/src/runtime_types.dart) is a
constant, one for each normal form, or is made from the words that stand for its
type variables. A program that makes types describes all of them, and another has
the texts of its constants instead.

A [function](pub/dartc_frontend/lib/src/function_values.dart) as a value is
an object. Its tag names the code and its fields hold what the code captures.
It copies a variable that nothing writes after the capture and shares a box for
any other. An extracted method holds its receiver. A function that captures
nothing is a constant, so naming it twice gives the same object. The object is
the first argument of its code. A call binds arguments to the selected
declaration after evaluating them in source order.

The front end knows the possible targets of most values and calls them
directly. Where a value is known by its type alone, a function built last
branches on the tags of all targets that got such a type and can take the
arguments. Where [many](pub/dartc_frontend/lib/src/open_calls.dart) take a
record as a general word, it makes that word once and leaves the choice among
them to the function that serves general words.
A member read through a wider type argument gives a function type that promises
only what every type argument allows. So each target checks what it takes, at
the call. [Decision](https://github.com/medz/dartc/issues/425)

### General Dart values

A caller can pass an integer, a String, null or an instance to the same
assertion. A successful
check may need only a comparison. A failure can call the receiver's Dart
code, build a message and throw. Both paths must work before optimization.

At a closed call, preserve the known scalar signatures above. When different
representations meet, [MIR](pub/dartc_ir/lib/mir.dart) makes the conversion
explicit. A parameter, result, block argument, field or captured variable
whose static type is wider than its numbers and records then holds one [general word](pub/dartc_ir/lib/ssa.dart). `Object` excludes
null. `Object?` and `dynamic` admit it. The static type still determines
which member checks are required. A function and its
[`call` method](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22484-L22488)
return the word of the actual target, even through a wider function type.
When targets disagree, convert each result at the join.

A record that becomes a general word gets an object of its own, a
[box](pub/dartc_frontend/lib/src/boxes.dart). The tag of the box tells which
fields are an int or a double as such. The others hold general words. The
static type of the record where it was made decides that, so records of one
shape can be in unlike boxes. Code that takes one out compares its tag with
that of the box for the type that it knows, and falls back to a function that
tells all boxes apart. The fallback is gone where the program makes only the
one. Type tests, equality and patterns read the fields of a box in place.

Evaluate the receiver and arguments in
source order, then check the selected entry, including covariant parameters.
An assignment evaluates its right operand once and returns that value even
when storage requires a conversion. A missing selector or an argument shape
mismatch can reach [noSuchMethod](pub/dartc_frontend/lib/src/invocations.dart).
The `Invocation` is an object with the list of the evaluated arguments, and
its selector and argument names are constants. A failed type check on a matched entry raises a type error.

| Word | Interpretation |
| --- | --- |
| 0 | null |
| 2 or 6 | false or true |
| Odd | Signed integer `n` encoded as `2*n + 1` for `-2^62 <= n < 2^62` |
| Nonzero, eight-byte aligned | Object with a class tag, including immutable data and numeric boxes |

[Lowering](pub/dartc_lowering/lib/src/general.dart) checks an integer by
decoding the tentative word. A larger integer or a double gets one raw
payload word. A known double keeps all its binary64 bits in either form.
An opaque reference can be forwarded, assigned to a compatible local or
compared with null.

For a result such as `value != null`, the zero test of the comparison bit
is its logical inverse. If this is its only use and the result must be a
word, both targets can emit the inverse condition directly. A shared bit
still has to preserve its original meaning.

A comparison of layouts on macOS ARM64 used 4,194,304 conversions through mutable cells. The table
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

A call with up to eight targets compares tags and calls the member directly.
With more, [a table](pub/dartc_frontend/lib/src/tables.dart) by tag gives the
function to call if it takes less space than the comparisons.
The tag is the index, so [tables](pub/dartc_object/lib/src/pack.dart) that have
the same functions wherever both have one can be one.
Other tables lie in the places that one leaves free. So that these are few,
[each family of classes](pub/dartc_frontend/lib/src/tags.dart) has tags in a row:
those that hold the same elements and functions of one type. How many a family
has is only known at the end, when the gaps between the rows are closed.
A test for the kind of a general value knows the tags of all that the program
converts. Its ranges go over every other tag, so they stay few. General values
have the first tags and null has the first of these. So one range has all objects,
which is what a `List<Object>` tests of a value that it gets.

[Equality](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16456-L16471)
evaluates both operands, handles null, then uses the left operand's operator.
Even a reference compared with itself can run an override. NaN compares
unequal to itself and the two zero signs compare equal.
[Identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8567-L8598)
uses integer values and double bits, including zero signs and NaN payloads.
[Constants](pub/dartc_frontend/lib/src/constants.dart) intern children before
parents and address them by relocation. A shared child needs one visit
even when many paths through the constant graph lead to it. [Record identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L773-L782)
asks for the same shape and identical fields, so a record needs no object.

[String](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/string.dart#L7-L35) contains immutable UTF-16
code units. A [String object](pub/dartc_runtime/lib/src/strings.dart)
holds a byte count and one byte per unit if every unit fits, otherwise two.
Concatenation widens narrow parts as needed and preserves zero padding.
This invariant lets [equality](pub/dartc_libraries/lib/core/string_search.dart) compare width, length and words. A slice of a wide
String is narrow if its own units fit. A UTF-8 view
borrowed by a writer must keep its owner alive for the entire call.
MIR retains the parts until lowering. Adjacent literals combine before
encoding so a surrogate pair can span two parts. The operands and any
user conversions retain their evaluation order.

### Lists

Lists, sets and maps are [Dart classes](pub/dartc_libraries/lib/core/list.dart)
over a [storage](pub/dartc_libraries/lib/primitives.dart), whose slots the
compiler reads and writes at the representation of their type. The front end
knows the classes only where a
[literal](pub/dartc_frontend/lib/src/collections.dart) creates one. A list owns
its storage alone and every alias of it is the list, so
[growth](pub/dartc_runtime/lib/src/release.dart) may replace the storage. What
was allocated last grows where it is, if no collection has marked it. Other
storage is copied and given back at once, unless a sort is still at work in
it. The block of a `StringBuffer` grows in the same way.

The collector takes any word of traced storage for a reference. Integers and
doubles therefore use untraced words and Booleans use one byte each. A
nullable number takes two words. All other elements are references or general
values. A slot that is cleared never keeps its element alive.

The collector never moves an object. A loop therefore computes the address
of a list's first element [once](pub/dartc_lowering/lib/src/arrays.dart),
while the storage itself stays a root.

The heap is one range of addresses that grows while what lives needs it. After a
peak the program goes on in all of it, since collections are rarer with more
room. Once it went without the peak for as long as it had run before, a full
collection [gives the empty pages back](pub/dartc_runtime/lib/src/peaks.dart) to
the system and lowers what the program may use before the next one. It waits
longer if it still needs a good part of the peak. Memory that was used once is
never taken for zero again, because a system can ignore what it is told about
pages.

A constant list is read-only data. The hash codes of keys are not known to
the compiler, so a [constant set or map](pub/dartc_frontend/lib/src/constants.dart),
and what holds one, is made when it is first evaluated and kept.
[Measurements and controls](bench/list_operations.md)

A `for`-`in` loop over one of these lists reads it by an index, and each step
[looks at the length](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/list.dart#L107-L113). The loop knows from the
type of the list how it holds its elements, which an iterator for all types does
not. Where a list of another class may come too, the loop asks once which it is.
Where the type is just `Iterable`, or no such list can arrive, the loop asks an
iterator.

### Library choices

The interfaces of the libraries leave these open.

- Adjacent strings are one interpolation.
- An interpolation makes the text of each value in order and then copies all of
  them once. A [StringBuffer](pub/dartc_libraries/lib/core/string_buffer.dart)
  copies at each write into a block that doubles, and once more for the result.
  A write takes the parts of an interpolation one by one, and the digits of an
  int need no text of their own.
  It is for text of many parts, where joining again at each step would copy
  what is already there. A program that never uses it holds none of it.
- [Random](pub/dartc_libraries/lib/math/random.dart) is an ordinary object whose
  field is the state of SplitMix64. The words of the system are a second class,
  which only `Random()` and `Random.secure()` reach. `sqrt` is one operation
  that the front end builds in place. Both reach the machine through
  `primitives.dart` and share nothing else, so neither needs a facility of
  its own.
- An [error](pub/dartc_libraries/lib/core/errors.dart) holds the values it was
  made with and becomes text only when asked. The text names the argument, the
  message, the limits and the value. The message is converted like in an
  interpolation, the value by `Error.safeToString`, which runs no code of its
  class. A range error knows that its value is a number and that its limits are
  integers, so a program without doubles keeps none of the code for their text. The error of a failed cast has only its name.

### Suspension

A body that can stop is [split](pub/dartc_lowering/lib/src/suspension.dart)
after the optimizer has seen it whole, and the parts are optimized once more.
Its call is an object with the function
that goes on, the number of the place and the values that the rest needs. Two
values share a field if no place needs both, and what is cheap to make again
is not kept. For `sync*` the
[front end](pub/dartc_frontend/lib/src/suspensions.dart) adds what makes a new
call for each iterator, and [Dart classes](pub/dartc_libraries/lib/iterables/generated.dart)
are the iterable and the iterator. For `async` the body gives the future that it
waits for, and [Dart code](pub/dartc_libraries/lib/async/bodies.dart) resumes
it from that future's listeners. With `async*` that code is the subscription,
which goes on with the body once the listener has the value that it stopped at.
While no task waits, the subscription goes on at once instead of in the next
task, which would be the same one. One future serves all rounds of an `await for`, since only its body sees it.
The object keeps nothing for a diagnostic: a stack trace that is recorded after
an `await` holds the functions that resumed the body and not who waits for it.
What a program schedules runs before the function that the process enters
returns. [One queue](pub/dartc_libraries/lib/event_loop.dart) holds the tasks and
a heap the timers, by their time and then by the order of their setting. The
queue is emptied before each timer. An export therefore blocks its caller while
a timer waits. Returning first would need a second entry through which the host
goes on, and could not promise that a batch is complete.

`print` writes to standard output without asking the library. Once the program
reaches code that changes [where lines go](pub/dartc_libraries/lib/printing.dart),
the functions that print are built again and ask it.

### Top-level integer bindings

A constant integer getter becomes its resolved value. Each writable
integer has one value word per isolate. A constant initializer supplies
its initial bits directly. For a computed initializer, a separate word
records whether the binding exists. A read triggers initialization only
while the binding is absent. An assignment binds it immediately.
An image lays out just the words reached from its roots.
An opaque call invalidates a cached read.
[Late-initialized getters](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L1784-L1807)

The frontend emits calls to accessors in the order the source executes. The
driver uses normal-return summaries to find which calls bind a variable. At a
join or a shared helper it keeps only the facts true on every incoming path.
An already-bound read needs only the value word. Earlier local declarators
execute before later ones; a neighboring library initializer does not execute
merely because it comes first in the source.
[Declaration order](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L1372-L1377)

An initializer may read its own variable, which evaluates it again. Binding
a final variable twice is an error, so its getter tests for that after the
initializer. The driver removes the test when the initializer cannot reach
the getter.

A C boundary widens signed Int32 arguments and returns the low 32 bits for an
Int32 result. Dart calls use the original word ABI. Before inlining, the
driver checks that a function with an omitted handler and its callees
return without throwing.

C entries share a mutex when binding state, a managed heap or
unproven termination makes concurrent entry observable. In a closed
integer library whose exports are all known to return, an entry that
depends only on its arguments can be ordered without that lock.
Internal Dart calls do not enter it. C receives no exception: one that leaves
an entry is reported and ends the process, as in a command. What the outermost
entry schedules runs before it returns.

On Linux another entry may hold the lock forever. A
[bounded, total integer computation](pub/dartc_driver/lib/src/export_order.dart)
can still run independently. Its result takes its place in the call
order at an aligned acquire read of the free lock after C conversion.
A busy lock sends it through the same wait queue as an exclusive call.
Other calls retain exclusive access throughout their observable work.
[Darwin mutex initializers](https://github.com/apple-oss-distributions/libpthread/blob/main/include/pthread/pthread.h)

### Whole-library MIR optimization

Name resolution respects Dart libraries and their `part` files. Once a
direct call has a resolved target, `dartc_optimize` uses the available MIR
body for inlining. It handles callees first. A call goes when the body takes
no more room than the call, not counting what [rarely runs](pub/dartc_libraries/lib/primitives.dart),
or when no other call needs the body. A program makes most of its calls in few
functions, and those are the ones that many others call. So a function
[takes in](pub/dartc_optimize/lib/src/busy.dart) one operation more for every
four of its callers. Failures are found, and a library names
the growth of its tables and buffers. A call there stays a call. A new object
that [only calls take](pub/dartc_optimize/lib/src/local_objects.dart) brings
their bodies with it, and those of the calls to which they hand it, so that its
fields become values. A function without room for all of these takes more once
it has shrunk. If a field holds a call
that has stopped, the body that goes on comes too. An iterator over a generator
is then no object, and the generator's variables are those of the loop. A call of a

A Linux library that never calls C owns a plain futex word: zero is free,
one held and two held with a contender waiting. On x64 each entry takes
the word itself with `LOCK CMPXCHG` and releases it with `LOCK DEC`, so an
uncontended call makes no call for the lock. A held word sends the entry to
wait, and a release that leaves one finishes freeing the word and wakes a
contender. This is the third mutex of [Drepper, *Futexes Are
Tricky*](https://www.akkadia.org/drepper/futex.pdf). A host C library may skip
its own atomic operations while its process has one thread. A library
image cannot know that, so its entries always make both accesses.
function that [only reads](pub/dartc_optimize/lib/src/repeats.dart) is made once
until something is written, so `map[key] = map[key]! + 1` looks for the key
once. A loop
stays a function where threads could run it or another function is equal to
it, since the linker keeps one copy of those. The same rules apply to an imported constructor and a local one. A declaration with only an interface
cannot be inlined. Native exports keep their ABI, and calls with an open set
of targets keep their dispatch semantics. [Dart libraries and parts](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20871-L20883)

For a private helper in a part that returns `(x, y)`, the optimizer substitutes
the evaluated arguments into the helper's MIR. Reading `_pair(x, y).$1`
then emits the same object as returning `x`. When a record crosses a surviving
call, each field comes back in its own registers, or in the caller's frame
when those run out. Positional fields precede named fields, which are in name
order. Field expressions still run in source order.

### Loops

A String never changes, so one read of its [length](pub/dartc_optimize/lib/src/reads.dart)
serves everything it dominates, and a read in a loop's header moves before
the loop. A check that repeats the loop's own test against that length
disappears.

Lowering [counts](pub/dartc_lowering/lib/src/count_down.dart) a counter
that only steps by one below an invariant bound down to zero. On AArch64
and x64 the decrement's own flags decide the branch. A
[walk](pub/dartc_lowering/lib/src/chains.dart) of adjacent instances
compares the loaded link with the address before the current one and
continues without waiting for the load. The cold edge passes the trip's
values on, so none of them stays live past its block and the sum keeps one
register.

[Each pure word](pub/dartc_optimize/lib/src/values.dart) is computed once on
the paths that repeat it, and parameters of a block that are always equal are
one, such as the length of a list built by one append per trip and the counter. Literals and the branches already taken decide what follows from them at
compile time. A comparison of an earlier block is made again where its result
is needed, because a branch keeps only flags.

[An object whose address never leaves its function](pub/dartc_optimize/lib/src/cells.dart)
is not allocated. Its fields are values, and a loop carries those it writes.

A field, class tag or array element that nothing has changed since it was
last [read or stored](pub/dartc_optimize/lib/src/loads.dart) keeps its value.
Two values can name one object, so a store changes that field of every
owner. An array element is never a field. A call or an allocation can change
everything. What a loop cannot change is read before it, if every trip reads it
and [no test](pub/dartc_optimize/lib/src/reads.dart) in between can tell what the
object is. A field that every
way to the loop's header knows, although the loop stores it, travels in a
block parameter. Of its stores, those of a word
[wait](pub/dartc_optimize/lib/src/write_backs.dart) for the end of the loop and
for the calls in cold blocks that may read them, if nothing else in the loop
reads them or calls.

A check goes where the paths to it [prove](pub/dartc_optimize/lib/src/ranges.dart)
its answer. The proof follows sums that cannot wrap and the tests on the way,
and argues by induction over the arrivals at a loop's header. After threads
have divided the loops, a loop that asks which of several numbers the last trip left,
as an inlined generator or a sum of a `num` does, gets a
[part for each](pub/dartc_optimize/lib/src/separate.dart) where that is decided,
if the parts are shorter than the loop with its questions. Then
[what each iteration would compute again](pub/dartc_optimize/lib/src/motion.dart)
moves before the loop. A constant that is no operand of the instructions that
use it [stays in a register](pub/dartc_isa/lib/src/held.dart) through a loop that
calls nothing, or only where it rarely goes.

A loop that only moves the elements of a list down while it counts up, or up
while it counts down, does what a
[move of all](pub/dartc_optimize/lib/src/shifts.dart) does, which goes before it
for ten elements or more. A list may start in the middle of sixteen bytes, and
the move aligns its stores, which a wide loop does not.

### Vectors

Two [vectors of `dart:typed_data`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/typed_data/typed_data.dart) are
identical only if they are one object, since the specification excepts no more
classes than those of numbers, booleans and null. So a vector is an object, with
the halves of its sixteen bytes in two fields. [Operations](pub/dartc_ir/lib/src/lanes.dart)
join the halves in a vector register and take the result apart again, which
costs nothing where another operation follows. The object goes with all others
whose address nothing asks for. A loop that makes it anew on each trip, such as a
sum, [passes its fields](pub/dartc_optimize/lib/src/passed_objects.dart) to the
next trip. Calls, fields and lists of objects see only the reference, and
suspended functions keep the halves.

### Native auto-vectorization

[Lowering](pub/dartc_lowering/lib/src/widen.dart) makes widths, addresses and tests
explicit, so the vectorizer works on LIR and serves every target. It takes an
innermost loop whose trips all go one way, count up by one, or in bytes by up to
an element, and only read, compute and write elements of one width, or add words
to sums. The bytes of an element can be in the other order. Before it goes a loop
that takes sixteen or more bytes a trip. The loop that was there does what is
left and tests the trip after the last. So a failure comes from the original
loop, after all that the trips before it wrote. Where that loop tests a trip at
the end of the one before, the wide loop leaves it at least one.

The way in proves the rest once. A whole step ends no higher than any limit that
a trip tests, and every condition that no trip changes holds. Of two accesses in
a trip, of which one writes, the later does not lie one to fifteen bytes above
the earlier. Otherwise the original loop runs alone, as when each trip writes
what the next one reads.

A branch in a trip that [only chooses](pub/dartc_lowering/lib/src/counted_loop.dart)
between values computes both, and every lane takes [its own](pub/dartc_lowering/lib/src/lane_choices.dart).
Lanes hold only the low parts of words, and a comparison is about whole words. So
it needs numbers that the elements can be. What a load and a mask give is known.
A word from outside the loop, such as a limit, is tested on the way in. ARM64
orders numbers of all widths. SSE2 orders only those with a sign that are
narrower than a word, so x64 exchanges the halves of the others and keeps its
loop for words. To clamp 1000 bytes a million times took 99 instead of 1623
million cycles on macOS ARM64, and C 627.

A [shift to the right](pub/dartc_lowering/lib/src/lane_shifts.dart) brings down bits
that lanes do not hold, so it needs the same numbers: those without a sign take
zeros and those with one copies of it. SSE2 has no shift of bytes, which move with
their neighbours, and multiplies two lanes of 32 bits at once, so a product of four
takes ten instructions there and one on ARM64. Words do not shift in lanes. Two at
once made `toLowerCase` a quarter faster for a thousand characters and slower for
up to a hundred.

An element of a [`Float32List`](pub/dartc_lowering/lib/src/single_lanes.dart) is a
double in Dart, and storing one rounds. A double has more than twice the bits, so
for one sum, difference, product, quotient or root of singles, rounding the double
gives what the operation on singles gives. Four are then in lanes. After more than
one operation, or with a number such as `0.1` that is no single, the doubles are in
two pairs of lanes instead, and each is rounded once. Sums of singles depend on the
order and keep their loop.

Each sum of words, or the bits that all of them or any or an odd number have,
waits for the trip before. The operation gives the same in any order, so a single
sum is taken in four parts at once and each of two in two parts. The parts come
together before the original loop, which adds the rest. The least or the greatest
of whole numbers is such a sum too, and took 486 instead of 2025 million cycles,
C 500. Narrower elements are added to their neighbours until there are two words,
and those to one of two parts. For 1000 elements each eight took 0.39 instead of
0.65 ns in a `Uint32List` and 0.50 instead of 1.12 ns in an `Int32List`, C 0.37. Two parts need 32 bytes, so ten elements of an `Int16List` keep their loop
and took twice as long as with one. What a loop counts fits in lanes, so four
vectors of it are added up at once, in 249 instead of 1077 million cycles, C 437. A sum of doubles
depends on the order, and so does their greatest, as `0.0` and `-0.0` are equal.
Both keep their loop.

Stores wait for nothing, but a processor starts one trip in a cycle and about
eight operations. A loop with stores, no sum and at most five operations besides
its counter and tests therefore takes 32 bytes a trip, one half after the other.
For `to[i] = from[i] ^ mask` with a `Uint32List` a call took these cycles on macOS
ARM64, C with clang 21 in the last row:

| Elements | 4 | 8 | 16 | 32 | 64 | 100 | 256 | 1000 |
| --- | --: | --: | --: | --: | --: | --: | --: | --: |
| 16 bytes, one trip left over | 38 | 38 | 42 | 46 | 57 | 67 | 107 | 334 |
| 16 bytes | 31 | 32 | 36 | 40 | 49 | 62 | 104 | 344 |
| 32 bytes | 37 | 32 | 33 | 38 | 43 | 56 | 72 | 196 |
| C | 45 | 49 | 40 | 40 | 45 | 48 | 64 | 186 |

[Overlapping views and failures](test/objects/lanes.dart) ·
[Choices](test/objects/lane_choices.dart)

To make such loops, [a loop that writes elements](pub/dartc_optimize/lib/src/rotation.dart)
tests once before its first trip. What each trip would read from the same
field then comes before the loop, and only where a trip follows.

The [order of blocks](pub/dartc_isa/lib/src/loop_order.dart) puts the test of a
loop within another one last if all trips jump back from one block, so that a
trip takes one branch less. What leads back only through a rare block is outside
of the loop for this. Edges into one block that need the same moves share
them.

### Arithmetic with an instruction of its own

Processors have instructions for some computations that Dart has no operator
for. The optimizer finds these in plain Dart, in any package, by what the values
are and not by the names or the order of the steps:

| What the code computes | x64 | ARM64 |
| --- | --- | --- |
| [The upper 64 bits of a product](pub/dartc_optimize/lib/src/products.dart) of 128, from the products of the halves of its factors | `MUL`, or `IMUL` with signs | `UMULH`, `SMULH` |
| The lower 64 bits, put together from the same products | `IMUL`, or the `MUL` above | `MUL` |
| [Which of two words is less](pub/dartc_optimize/lib/src/carries.dart) without signs, and so what a sum carries | `CMP`, `ADC` | `CMP`, `CINC` or `ADC` |
| [Two shifts](pub/dartc_optimize/lib/src/values.dart) that turn a word of 32 bits | `ROR` | `ROR` |

A function for the upper word can look like this:

```dart
int multiplyHigh(int a, int b) {
  final x = a & 0xffffffff, y = a >>> 32, u = b & 0xffffffff, v = b >>> 32;
  final middle = y * u + (x * u >>> 32);
  final other = x * v + (middle & 0xffffffff);
  return y * v + (middle >>> 32) + (other >>> 32);
}
```

The carries can also meet in one sum of three halves, any sum can add up in
another order, and `>>` in place of `>>>` for the upper halves makes it the
product of numbers with signs. What the optimizer replaces is exactly the upper
word for all factors: a sum that could go over 64 bits on the way stays as it
is. Code in another form is right too, and only slower.

Dart compares ints with their signs. Code that needs the order without them, as
for the carry of a sum `s` of `a` and `b`, turns the highest bit of both words
first, with `^`, `+` or `-`:

```dart
const lowest = -0x8000000000000000;
if (s ^ lowest < a ^ lowest) high++;
```

The libraries here use the same: `BigInt` and the text of doubles have
[functions in plain Dart](pub/dartc_libraries/lib/core/wide.dart) for the upper
word of a product and for carries.

No package has operations that others do not. [A test](test/code_rules_test.dart)
keeps the names of packages out of the compiler, and
[another](test/instructions_test.dart) counts the instructions.

### Native ISA contract

The [assembler interface](pub/dartc_isa/lib/dartc_isa.dart) takes physical
registers and byte positions. Each ISA encodes its own operands, resolves local
labels and returns a `TextSection` with final symbol and relocation offsets.
[AArch64](pub/dartc_aarch64/lib/assembler.dart) shares instruction encodings
with the emitter. [x86-64](pub/dartc_x86_64/lib/dartc_x86_64.dart) widens
short jumps that cannot reach their target. When this changes the layout it
also returns the offset map for stack maps, handlers and source positions.

`dartc_aarch64` and `dartc_x86_64` implement `dartc_isa`. Each owns its opcodes,
addressing modes and encodings, and selects instructions allowed by the requested
CPU features. Both emitters use the [linear scan](pub/dartc_isa/lib/allocation.dart)
and [parallel moves](pub/dartc_isa/lib/moves.dart) in `dartc_isa`. Each supplies
the allocatable and preserved registers and the argument and result locations.
On ARM64 several [tests that choose](pub/dartc_aarch64/lib/src/joined.dart) one
of two sets of values become one condition of conditional comparisons, which
takes no more instructions than their branches. On x64 it would take more bytes,
so the branches stay there.
The x64 emitter reserves RDX and RAX for a hardware divide and spills values
live across a call when their register class has no preserved registers.
Where registers run out, dartc [chooses the values for
slots](pub/dartc_isa/lib/src/spills.dart) from all points of the function that
need too many, so one value that is rarely used while others come and go leaves
its register to all of them. What a slot costs is the stores and loads, as often
as their blocks are estimated to run. The scan then starts again without these
values. A function that never runs out is scanned once.
A value that only [cold calls](pub/dartc_isa/lib/src/cold_calls.dart) interrupt may
stay in a register that they change. Each of them stores and loads it. On ARM64
the entry can store a parameter instead: that takes the space of a frame which
saves no register, so it costs no instruction. If a function has only such calls, each
can have a frame to itself, which the other paths then need not build. Two that
need a whole frame share one, which takes fewer bytes. The tables of Windows for x64 allow a frame only from the start.
After the scan, values [exchange registers](pub/dartc_isa/lib/src/recolor.dart)
where that saves moves, first of all in loops.
While they emit straight code, both emitters know [which places hold the same
word](pub/dartc_isa/lib/dartc_isa.dart). They write no word where it already is, and
x64 takes one from a register rather than from the frame.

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
zero-filled storage. A command that only loads C functions needs writable addresses but no initial pointer bytes.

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

A PE image keeps everything that the loader reads and never changes later in
`.rdata`: the import slots, constants, both name tables and the
[unwind descriptions](pub/dartc_object/lib/src/coff_unwind.dart). `.reloc`
exists only for words that hold addresses. Windows finds callers in tables
rather than frame records, so each function with a frame lists the
instructions that enter it. The [image](pub/dartc_windows/lib/src/image.dart)
and the object writer encode the same list. On ARM64 a description covers the
part of the function that has the frame. It has one code for each instruction,
and none for those that end the frame, since they cannot fail.
[Exception handling on x64](https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64) ·
[on ARM64](https://learn.microsoft.com/en-us/cpp/build/arm64-exception-handling)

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
the information its loader needs to bind the call.

For an executable the driver starts from the resolved `main`. When it owns
every reachable body, it can compile a synchronous `void` entry, ordinary
helpers and members of the libraries. If `main` takes the arguments, a
[library function](pub/dartc_libraries/lib/core/arguments.dart) makes their
list from the vector of the process. A `main` that ignores them needs no entry
code.
On macOS, LC_MAIN names the C entry directly. On Linux the
[entry](pub/dartc_linux/lib/src/start.dart) depends on the imports left
after binding the services of the reachable program. A hosted command
passes the initial arguments and the loader's finalizer to
`__libc_start_main`. A closed command enters from the kernel.

### Features loaded while a program runs

What a program imports deferred is part of its one file. With `--split`, an
executable gets a directory `<output>.features` beside it. Each deferred import
names a feature. Its libraries are those that its import reaches and the start
of the program does not.

After optimization, the [driver](pub/dartc_driver/lib/src/features.dart)
follows the machine code from `main` and stops at functions of these
libraries. What it finds is in the executable. Every other function and
constant goes to a module: one for each feature, and one for each set of
features that share code. That is safe because the start of a program reaches
a function of a feature only behind the check that its prefix is loaded, or
through an object that the code of the feature made. The heap, all variables,
the class layouts and the runtime stay in the executable, so a feature works on
the same state as the rest. A table for calls that several classes answer is
in the executable too if that uses it.

The executable reserves zero-filled address space for each module. The linker
binds a module for its place there, and the executable for the module, so a
call between them is a direct one and needs no table or loader. Each module has
the frame, handler and name tables of its functions. The collector, a throw
and a stack trace find them from the address of the code.

`loadLibrary` maps the modules of its feature. A module starts with the
identity of the build that made it. One that is absent, incomplete or from
another build completes the future with a `DeferredLoadException`, and the
program goes on. A later call looks again, so the host decides when files
arrive. Isolates share a module, and one of them loads at a time. macOS maps
only signed code, so a module for it ends with an ad-hoc signature. Windows
maps no file over a part of an image, so the loader reads the code there and
makes it executable. The table of the executable, in which Windows finds
callers, has the functions of all modules from the start.
`manifest.json` tells which modules each feature needs, with their sizes and
digests. [Loader](pub/dartc_libraries/lib/system/features.dart) ·
[Tests](pub/dartc_command/test/split_test.dart) ·
[Split and whole builds compared](bench/split.md)

### Linux programs without imports

The driver follows calls from the emitted code, including other services
called by a service. On Linux it supplies only those
[kernel calls and machine operations](pub/dartc_linux/lib/src/syscalls.dart).
For example, a scalar C export needs no allocator. An export with a heap
maps its pages directly and uses its own lock. The extent of a block of C
memory is a power of two, and each extent has a lock and a list of its freed
blocks, which serve the next requests. Blocks below a page share pages, which
stay with the program. Of larger ones it keeps at most one more than are in
use, so its mappings are at most twice what is in use and one block. Above
32 MiB a block is a mapping that ends when it is freed. The first reading of a clock in a command
[finds](pub/dartc_linux/lib/src/services/clock.dart) the function that the
kernel maps for it, by the address that comes after the environment on the
initial stack. Without one, and in a library, a reading is a system call. An
open program gives the
compiler's private calls distinct names, so a surrounding caller can still
use its own allocator, thread library and errno.

An executable without imports is a position-independent ELF image with
neither `PT_INTERP` nor a dynamic table. The
[startup sequence](pub/dartc_linux/lib/src/standalone.dart) obtains the
load address by PC-relative addressing. Each pointer slot holds the byte
offset of its target from that address, and `.relative` tells where the
slots are as RELR does: a word with the offset of one slot, then words
with a bit for each of the 63 words that follow. The entry adds the load
address to each slot once, so the file backs every slot.
No code page needs a write. With relocatable constants it seals their
mapping read-only before calling Dart and stops on a failed seal. Mapping
the prefix up to the maximum page boundary keeps the entire interval
mapped even on a kernel using smaller pages. With no pointers or no
constants the corresponding work is absent.

The command entry reads `argc` and the start of `argv` on the initial stack and
calls the program with the platform C calling convention. When the object
specifies an ELF finalizer, the entry runs it once on normal return and
keeps the status in a callee-saved register. It then passes that status to
`exit_group`. Shared libraries keep dynamic tables
for the loading host and have no `DT_NEEDED` entry when closed. A C
caller may bring its own dependencies. A program that opens a library
or looks up arbitrary process symbols still needs a host with dynamic
binding. dartc itself is a closed command.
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
[Public print contract](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/print.dart#L7-L18) ·
[Decimal conversion](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/int.dart#L391-L396)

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
The unused C exports, allocator and collector are absent. [Public library declaration](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/print.dart)

### Native calls

The [C caller](test/library/abi/caller.c) calls `math_add(40, 2)` and moves
a `Point` by value. [The Dart caller](test/library/abi/imports.dart) looks up
C functions and passes a pointer back to its owner. Both directions use one
resolved [native signature](pub/dartc_frontend/lib/src/native_exports.dart). The generated
header describes the same fields and parameter types as the entry.
[`Struct`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/struct.dart#L49-L94) and
[`Union`](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/union.dart#L7-L51) fields view the enclosing
storage. A [pointer](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/ffi.dart#L40-L45) denotes an
address in C memory. [Indexed Int64 access](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/ffi.dart#L773-L791)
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

For a new target, [CAbi](pub/dartc_ffi/lib/src/convention.dart)
selects the C ABI and the [driver](pub/dartc_driver/lib/src/foreign.dart)
supplies the loader options. The front end and
[lowering](pub/dartc_lowering/lib/src/foreign.dart) share a
[ForeignPrototype](pub/dartc_ir/lib/ssa.dart) with register classes,
strides, stack offsets and indirect storage. Only the ISA's
[RegisterFile](pub/dartc_isa/lib/src/registers.dart) assigns physical argument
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
[Library lookup and close](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/dynamic_library.dart#L50-L130)
and native memory operations stay in source order on the caller thread.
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

[Two opens of one file](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/dynamic_library.dart#L25-L35)
may share an OS handle. The [library](pub/dartc_libraries/lib/ffi/dynamic_library.dart)
that a program opened is an object shared by its aliases, and closing it
clears the handle there before the loader is called. A later lookup through
that object fails even if another open keeps the image resident. Previously
returned addresses still depend on the OS. The object reports its use after
that as a [StateError](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/errors.dart#L607-L619) and a missing
library or symbol as an [ArgumentError](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/errors.dart#L146-L163).
These error types are compiler choices. The [first matching clause](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19254-L19286)
handles it. A handler for ArgumentError also covers its subtype
[RangeError](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/errors.dart#L241-L242).

A scalar signature alone gives no ownership or thread-affinity guarantee.
[Independent Dart work](test/parallel/foreign.dart) can still run on
workers and join before the native call.

### Code assets

A closed command resolves [native calls](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/ffi.dart#L2683-L2691)
only after evaluating their arguments. A successful binding keeps its library
alive and publishes its address. [Opening a code asset](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/dynamic_library.dart#L37-L51)
acquires a separate loader reference. A constant ID needs no index.
For an argument supplied at run time, compare UTF-8 bytes against the
referenced supply names and recheck the last match before a binary search.
A [row](pub/dartc_driver/lib/src/asset_index.dart) holds two offsets
relative to the start of the table. One selects the key. The other selects
the flags, the name passed to the loader and a diagnostic. The process
and bundle choices each need one flag byte only in tables that offer
that kind of supply. Only a failed open reads the diagnostic.

Bundled names start with `@executable_path/./` on macOS or
[`$ORIGIN/`](https://gabi.xinuos.com/elf/08-dynamic.html#substitution-sequences)
on Linux. Passing an already expanded absolute path to
[`dlopen`](https://man7.org/linux/man-pages/man8/ld.so.8.html)
would let the loader interpret an executable directory named `$LIB`
as another substitution. The loader expands the directory once. For
Linux, [placement](pub/dartc_assets/lib/src/supply.dart) also changes
the dollar sign of any such token in a bundled filename to `@`, retaining
the byte length. The program and the report use the same name. A
collision between different source names fails before writing. So does a
library whose SONAME is the unexpanded name of another placed one, which
glibc would accept in its place.
Only an uncaught error needs the directory for display. A failed open of an
explicit supply cannot try the process. Only a symbol miss after a
successful open can do that.

dyld also looks for libraries by install name and in the directories of
`DYLD_LIBRARY_PATH`, with the suffixes of `DYLD_IMAGE_SUFFIX`. No install
name has the spelling above. A command with bundled libraries starts in a
[check](pub/dartc_runtime/lib/search_path.dart) that runs first. It compares the device and inode of each file those variables
select with the placed one and refuses to start if they differ. Without
the variables it costs two `getenv` calls.

### Native callbacks

A [`NativeCallable`](pub/dartc_libraries/lib/ffi/callables.dart) gives C the
address of a function that calls one of the program. The front end
[builds that function](pub/dartc_frontend/lib/src/callbacks.dart) for the
native type, and C enters it as it enters an export. It makes Dart values of
the arguments, and a throw that reaches it gives C the exceptional value.

A callback that needs nothing but its code, such as a top-level function, has a
C function of its own that calls it directly. Any other shares one C function
with all of the same native type and gets a
[trampoline](pub/dartc_libraries/lib/system/memory.dart): a few instructions
that put the address of the data next to them in a register without an argument
(x15 or RAX) and go on with the shared function. The data tells which callback
to run. New callbacks take new pages of the same instructions. macOS maps the
signed page of the program once more. Linux maps a file in memory that holds a
copy, as a loader does. No page is ever both writable and executable.

A local callback must run on the creating thread, which its C function checks
before it loads a Dart reference. A Linux command entered directly by the
kernel compares [thread IDs](https://man7.org/linux/man-pages/man2/gettid.2.html).
Two live threads have distinct IDs even without a thread control block.
A command that opens native code has a host-initialized System V thread
pointer in
[TPIDR_EL0](https://github.com/ARM-software/abi-aa/blob/main/sysvabi64/sysvabi64.rst#106aarch64-tls-systemv-design-choices)
or [%fs:0](https://gitlab.com/x86-psABIs/x86-64-ABI/-/blob/master/low-level-sys-info.tex).
Darwin uses `pthread_self` and `pthread_equal`.
Calling the local entry on a different thread aborts the process.
The [Linux abort path](pub/dartc_linux/lib/src/services/kernel.dart) unblocks
only `SIGABRT` on that thread before sending it the signal with
[`tgkill`](https://man7.org/linux/man-pages/man2/tgkill.2.html).
The [host's handler](test/callbacks/host.c) can exit there. If the
handler returns, or if the host ignores the signal, the entry restores
the [default disposition and raises the signal again](https://man7.org/linux/man-pages/man3/abort.3.html).
Exiting with status 134 would be observable as a normal exit. It is a
last resort if signaling fails. The 32 bytes for the action also hold
the eight-byte mask for the earlier unblock.

The C function of a listener runs on any thread. It copies its arguments into
the [mailbox](pub/dartc_libraries/lib/mailbox.dart) of the thread that made the
listener and touches nothing else of the program. A mailbox is a chain of
chunks. A sender takes room at the end of the last chunk with one
compare-and-exchange, writes, and marks the message as complete with another
in the bits at the start of the chunk.
No sender waits for another, and the order of taking room is the order of the
messages. The owner reads up to the first incomplete message, whose sender
wakes it later: a sender that finds the owner asleep writes to a pipe among the
descriptors that the event loop waits for. An owner that finds more messages
itself looks at the other events without a wait and writes nothing. The owner keeps a mebibyte of the
chunks that it has read for later messages, of which only the bits have to be
zero again, and unmaps the others.

An open callable keeps the program waiting unless `keepIsolateAlive` is false.
Closing a listener sends a last message, so that every one sent before
[is delivered](test/callbacks/sequence.dart) and only then its trampoline
serves again. A caller that needs a final delivery can close from that delivery
as in [the batch example](test/callbacks/batch.dart). A pointer in a message
belongs to the sender until the callback [frees it](test/callbacks/listener.dart).
A command with only listeners needs no suspended Dart frame across a C call.
`NativeCallable.isolateGroupBound` is refused where the program can reach it. Its
[declaration](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/ffi.dart) calls it experimental. The function would run
on any thread at any time, so the heap, the static variables and every library
that it reaches would have to be safe for that. No program pays for this yet. A
listener serves C that calls from any thread.

A local callback of a [library](pub/dartc_driver/lib/src/library_entries.dart)
belongs to no thread. It takes its turn among the exports, so whichever thread
calls it is the one that runs the library, and another waits. C that waits in a
call of the library for such a thread never continues. What a callback or an
export schedules runs before C goes on, unless code of the library waits for C
at that time. Then it runs once that code is done, as after any other call.
[C caller](test/library/callbacks.c)

`NativeApi.initializeApiDLData` leads C to all functions of `dart_api_dl.h`,
[written in Dart](pub/dartc_libraries/lib/ffi/api.dart). A handle is a place in
a [table](pub/dartc_libraries/lib/ffi/handles.dart), and a call of C has a scope
for it. A thread-specific value tells which isolate C is in. An executable of
Linux has a thread-local word for it, which takes no call. A finalizer runs in
the collector. A handle that it deletes there leaves the table later.

`Dart_PropagateError` leaves the functions of C. In a program with these
functions, `enterC` also keeps the preserved registers and the stack pointer in
the record of the suspended frame. Going back there, the caller finds the error and throws it. An error without an exception
ends the program instead, since no Dart code may catch it.

The [resource caller](test/callbacks/resources.dart) borrows a C release
function for the lifetime of its [native finalizer](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/ffi/native_finalizer.dart#L345-L410).
It detaches one token before explicit release. A second attachment survives
until collection or orderly shutdown. This runtime runs cleanup on the
owner. The public interface permits an arbitrary thread.

### Messages

A [port](pub/dartc_libraries/lib/isolate/ports.dart) receives through a
[mailbox](pub/dartc_libraries/lib/mailbox.dart), where any thread adds a
message without waiting for another. A message with objects is a
[copy](pub/dartc_libraries/lib/isolate/copying.dart) of all that the root leads
to, one object after the other, in memory outside every heap. The layouts of the
collector tell where the references are, so no class needs code of its own. A
reference in the message leads to the one before it, and all to the place of the
object in the message. The receiver copies the objects at once into memory for
one array and adds its address to each, before anything can collect. Notes after
the objects tell of what needs more than that, such as tables by hash codes.
Constants of known words keep their address. A constant that leads to a set or a
map needs hash codes, so each isolate makes it when it first asks for it. Its
number stands for it in a message, and the receiver has its own. [Transferable bytes](pub/dartc_libraries/lib/isolate/transferable.dart)
belong to one object or one message, and die with it. Their buffer keeps that
object alive. Bytes borrow an address in another object, and some objects belong
to one isolate. The [front end](pub/dartc_frontend/lib/src/messages.dart)
tells which classes these are.

### Isolates

An [isolate](pub/dartc_libraries/lib/isolate/life.dart) is a thread with an
event loop, a mailbox and a heap. In a program that starts any, all that an
isolate has for itself lies in [one block](pub/dartc_runtime/lib/src/isolates.dart):
the variables, which start as a copy of their first values, the heap, the
suspended frames and the signal stack. A register that no other code uses holds
its address, X28 on ARM64 and R15 on x86-64, so an access costs what an
absolute address does. Any other program keeps its variables at addresses of the
image and has that register for values.

C can use the register before it calls back. Each function that such a program
gives to C is therefore a trampoline, whose data has the address of the block.
All isolates share the one [pool of helpers](#scheduling-and-lifetime). A loop of
one that finds it in use runs alone. Before an isolate takes the pool it touches
the stack that it needs until it gives it back, so one that ends with an exhausted
stack never keeps it.

A new isolate finds its first message in its mailbox, with the function to call
as a closure like in any message. Commands for an isolate come through a second
queue before other messages, so a paused one still hears them. The process ends
with the first isolate.

The kernel takes longer to map the address space of a heap than to start a
thread. So the last isolate that ended leaves its block to the next one, with its
heap unless that has grown, and also the chunks and the wait of its mailbox and
its stack. A thread may still run on that, so on Linux the next one waits until
the kernel clears a word there, and on macOS it joins the thread before. With a
C library Linux keeps stacks itself. Each is one word that all isolates share. Who takes it by a
compare and exchange has it alone, and any more are unmapped. The variables and
the state of the heap start again as in new memory. The heap itself needs no
clearing, since the allocator takes no memory of the first size to be zero.

An isolate closes [what it has open](pub/dartc_libraries/lib/system/open_files.dart)
before others hear that it ended, on every host and also when its stack is
exhausted. For that the numbers of its files, sockets, pipes and processes are in
a table outside the heap. Only one isolate has a file, so an object with one
cannot be sent. A program that starts no isolate keeps no table, since all its
files end with the process.

A mailbox keeps its address, since a port of an ended isolate can lead there for
as long as the program runs. A [later isolate](pub/dartc_libraries/lib/mailbox_lives.dart)
gets the same words all the same. The numbers of ports, capabilities and commands
go on from one isolate to the next, so what is meant for an earlier one is
refused. Only words that C has are never used again, as only its receiver can
read what C sends.

What `Isolate` says about packages comes from the [file that the environment
names](pub/dartc_libraries/lib/isolate/packages.dart), which each isolate reads
once. Reading it and looking a package up make objects, which belongs to the
owner, so no helper takes part. Only a program that asks holds this code.

C [posts](pub/dartc_libraries/lib/isolate/c_messages.dart) its own objects to a
port from any thread. `Dart_PostCObject` writes them one after the other into the
message without an object of Dart, and the receiver makes values of them. A
program that lets C do this has that code, and no other. A
[port of C](pub/dartc_libraries/lib/isolate/native_ports.dart) has an isolate of
its own, which calls the handler for one message after the other.

### Secure connections

A session of [TLS](pub/dartc_libraries/lib/tls/tls.dart) works on memory, and a
raw socket moves its bytes, so a new connection and one that becomes secure later
are the same. What each library of the system can do for a client or a server is
[a small record](pub/dartc_libraries/lib/tls/abilities.dart), and one function
chooses among these records for each connection. OpenSSL is asked for its
versions, and Network.framework for its functions. A log of keys that the best
library cannot write completely is an error, since a library with an older
version would make the connection weaker.

[Network.framework](pub/dartc_libraries/lib/tls/network_framework.dart) works on
threads of its own. TLS stands there between two framers, the public interface
for a protocol of the program. The lower one sends the output to the mailbox of
the thread that owns the session and delivers the input from there, so the
connection below it sends nothing. The upper one does the same with what is not
encrypted, so that a part passes both and TLS in one call. The [functions that run on those
threads](pub/dartc_libraries/lib/tls/network_events.dart) only write messages.
The owner judges certificates and calls the program. Resumption is off, because a
resumed session would not ask whether to trust the other side. The program waits
until the library has let go of a session that was closed.

OpenSSL and Secure Transport ask for their bytes. A [transport in
memory](pub/dartc_libraries/lib/tls/memory_transport.dart) gives them what came
and takes their records, each with one copy.

[Schannel](pub/dartc_libraries/lib/tls/schannel.dart) works on memory as well.
Each connection has its certificate judged here, also one that resumes a session,
by an [engine](pub/dartc_libraries/lib/tls/schannel_identity.dart) that knows the
roots of the program. A process of the system signs, which finds only keys with a
name, so a private key has a random one until Schannel holds it.

### Runtime support

The closure returned by `counter(10)` yields 10 and then 11. A second counter
started at 20 keeps its own state. If lowering places the captured variable on
the heap, it can emit a call to an allocation helper in `dartc_runtime`.
The language requires the closure to observe its captured variable. The choice
of storage belongs to the compiler. [Dart specification, function closurization](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13694-L13701)

### Libraries

The libraries in `dartc_libraries` are Dart code that is compiled with the
program, so an image holds only what the program reaches. `Uri.base` reads the
current directory and needs none of `dart:io`. A program that reads files has
no code for processes, sockets, changes of files or compression. The waiting
for events takes what else it waits for as a function, because a class that
alone implements a type is code of every program that names the type.
[Which program needs which service](test/libraries_test.dart)

UTF-8 is read in [one place](pub/dartc_libraries/lib/utf8.dart), for
`dart:convert` and for the names and texts of the system. `AsciiCodec` finds
its first other byte there too. A chunked conversion to a `StringBuffer` gives it
the bytes, which it decodes where it keeps its text. The formats of `dart:io` compression are Dart
code without a library of the host.

No tool can attach to a program to record a timeline. Tracing is therefore
never active: `Timeline.timeSync` calls its function and gives what that gives
or throws, and the other events of `Timeline` leave no code.

### Heap and collection

A reference can remain live in the caller while another function allocates,
updates an alias or calls C. The caller and callee use the same
[layout](pub/dartc_runtime/lib/src/layout.dart) and pass the same pointer.
[HeapPlan](pub/dartc_runtime/lib/src/heap.dart) selects the descriptors and
services that reachable code needs. A program with no managed storage
requires no collector, heap state or root map.

A heap never moves, so its first allocation reserves the 13 GB of addresses that
it and its tables can grow into. Linux by default refuses a mapping larger than
its memory and swap space, so the reservation there is without a promise of
memory (`MAP_NORESERVE`). Windows commits pages as the heap grows. Where Linux
limits addresses (`ulimit -v`) or counts every mapping
(`vm.overcommit_memory=2`), the reservation can still fail. The program then
says that there is no memory for the heap and ends with status 1, as it does
when the heap is full. A library says so too and aborts, since the process is
not its own.

A collecting call publishes live references at their final frame offsets.
The [frame table](pub/dartc_runtime/lib/src/frames.dart) indexes those
locations by the return address after branch relaxation. The collector
walks the frames and visits globals and registered native roots too.
An older object that acquires a young reference enters the remembered set
through the [store barrier](pub/dartc_runtime/lib/src/barrier.dart). A loop
that stores into one object on every trip tells of it [ahead](pub/dartc_lowering/lib/src/barriers.dart),
and again only behind an allocation or a rare path that may have collected.
Of an array of 512 elements or more it remembers the kilobytes in which
something was stored, so that a collection does not look through the rest.
The mark bitmap has a word for each: a wide object marks only its ends.

A [captured](pub/dartc_frontend/lib/src/closures.dart) general variable
shares one box with all readers and writers of the binding. The box has a
descriptor for the traced slots. A raw integer, boolean or double in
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
puts small objects into the narrow spans between those that live, in the order
of their addresses. It finds these in the marks, a word of them at a time, and
does not touch a span before it is used. Spans of 1 KiB and more are indexed by
size after each collection. Large objects need them, so small ones get one only
if the next narrow span is too short or none is left.
What follows the last mark is granted at once, and the search ends there: marks
do not tell what is new in it.
What the program may allocate between two collections pays for what each of
them reads again: the stack, the older objects that changed and the marks. It
grows with the root of what a full trace reads, where the cost in time and the
cost in memory together are least. Numbers and text in an array count for
neither.
Before the arena grows, the collector traces the older objects too if enough
of them may have died. An object of any width takes a constant time to mark,
and the work stack holds one place in each array that is being read. An array
for which the arena grows is cleared only up to where it grew, since the
memory after that is new and zero.
[Several threads](pub/dartc_runtime/lib/src/sharing.dart) mark a large heap.
Each has a short work stack of its own and leaves the older half of it on that of
the heap when nothing is there for the others. The first mark of an object, set
with an atomic operation, tells which of them has it. The threads read an object
only after the cache had time to fetch it. They start once a collection has found
that there is much to mark, and end with it. A thread that finds nothing to do
for a while ends sooner. A collection does all of this alone if the process may
use one processor only, or while another isolate has the threads.
Private objects can stay in a frame when their lifetime and all borrowed
references fit within that frame. Native workers receive only independent
scalar work. The owner retains the managed references until the join.

[Weak references and attachments](pub/dartc_runtime/lib/src/lifetime.dart)
have explicit edge kinds. A reachable key can make its associated value
reachable, so marking continues until no new keys are found. Unreachable
weak targets can then be cleared. The [libraries](pub/dartc_libraries/lib/core/weak.dart)
build Expando, WeakReference and both finalizers from three such objects. Dart
callbacks are discretionary. Native resource ownership must account for both
collection and shutdown. When native bytes have grown by half since the last
collection, the next object that the program makes brings a full trace.

An object, static or shared library can allocate in its exported Dart bodies.
C passes scalars, native addresses and by-value aggregates. It holds no
Dart reference the collector must find. The collector walks
Dart frames from the allocation outwards. A return address outside the
frame table ends this segment. In an image with reentrant native exits,
every Dart frame keeps roots live across collecting calls in its own
slots. A call of C goes through [`enterC`](pub/dartc_ir/lib/src/c_values.dart),
which publishes the frame pointer of the caller and the address to which C
returns. This identifies the map of the suspended frame without changing the
native call's argument or result convention. The collector resumes there without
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

An export that allocates keeps nothing it made once it returns to C,
unless it stores an argument. On return it puts the young cursor back where
the call found it, unless a refill replaced the grant meanwhile, so the next
call reuses the same memory. A body that no Dart code calls takes the lock
and rewinds itself, and C enters it in one frame. Any other export keeps an
adapter that does the same around a call to its body.

Short lists stay in the heap too. With up to 128 nodes in the frame of the call
and no lock, 4,000,000 lists of 3 nodes took 15 instead of 28 ms on an M3 Max, and
written by hand 15.5 instead of 39.8 ms on a Neoverse N2 and 21.3 instead of 42.4
on an EPYC 7763. Longer lists still need the heap, so each such export would have
both ways, [92 bytes more on ARM64](bench/lists.md#short-lists-for-c), and speed
may not grow programs.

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

### Throwing

A call with a handler ends its block with `Catch`, which has one edge for a
return and one for a throw. The call has no value on the second edge, and
`CaughtObject` reads the general value that was thrown. Nothing runs at the
call itself, so a call costs the same with a handler.
[Throws](pub/dartc_optimize/lib/src/throws.dart) removes the handlers of calls
that cannot throw. A body that no call with a handler leads to reports what it
throws at once. The error of a failed check is a constant object.

A block that calls what never returns ends there, with
[Stop](pub/dartc_ir/lib/src/transfers.dart) for its transfer: no result, no reload of
what the function saved and no jump follows, and the call needs no frame.

A throw records a stack trace only in a program with code that reads one: a
clause with a second parameter or `Error.stackTrace`. There each failed check
makes an error of its own. The trace holds the functions around the throw,
found from their return addresses in a table of names, and is written in
[dart:core](pub/dartc_libraries/lib/core/stacktrace.dart). A function that was
inlined is not in it. [The table](pub/dartc_driver/lib/src/traces.dart) holds
each part of a name once and two bytes for the start of a function.

A program has far more checks than handlers. So
[one function](pub/dartc_optimize/lib/src/throw_ends.dart) for each kind of
failure makes the object, records the trace and throws, and a failed check only
calls it. A throw of any other object shares what follows the making of that.

Otherwise a call that has a handler tells it: the instruction after the call
[has no effect](pub/dartc_ir/lib/src/throws.dart) but holds the distance to the
handler, so a throw that the caller catches reads one word of the code and goes on
there. For any other call `throwObject` looks for the return address in a
[table](pub/dartc_runtime/lib/src/unwinding.dart), from the innermost frame
outwards. It has three bytes for each range of the code whose frames a throw
leaves in the same way: it passes a frame that saved nothing or loads the
preserved registers that a frame saved, including the floating-point ones. A
function that does not catch its own throw knows how it leaves its frame. If one
instruction loads what it saved, it enters `throwOutward`, which starts at the
caller. A handler gets the frame record and derives its stack pointer from it. If
no frame of the image has a handler, the value is reported above all the frames.
No throw crosses a frame of C, so an export that one can leave is refused.

### Stack exhaustion

An exhausted stack [ends the isolate](https://github.com/medz/dartc/issues/424)
and no handler of the program runs. No code tests the stack. A frame larger
than a page touches its pages in order, so the first access outside the stack
is close to the stack pointer. A command whose call graph has a cycle installs
[one signal handler](pub/dartc_runtime/lib/src/overflow.dart) and a signal
stack at its entry. The handler reports a fault near the stack pointer and
exits. For any but the first isolate it goes on at the start of the exhausted
stack instead, with code that ends the isolate. Its objects can be in any state
then, so what it has to say at its end lies ready outside the heap. It may have
ended inside the allocator of C, so it closes its queue of events and leaves its
mailbox to the next isolate that starts, which frees the messages. Any other
fault keeps its default action. A command without a cycle
has neither, and a library called from C installs nothing in its host. Helper
threads only run tasks whose calls fit in a small part of their stack.

## Native parallelism

Every target has the same
[analysis](pub/dartc_optimize/lib/src/scalars.dart) on optimized MIR, unless the
program may only have one thread or goes without optional optimization.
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
feeds `g`, the calls stay in order. Each group becomes a function, whose frame
holds the records that the helpers read. The caller keeps no address in its own
frame and can still end in a tail call. It compares the counts first, and makes
short calls itself. Calls whose counts are known or
[proved](pub/dartc_optimize/lib/src/ranges.dart) to be small take no part, so
they cost no comparison. A [counted sum](pub/dartc_optimize/lib/src/reductions.dart)
can also split on its own when the term depends only on the index and
scalar arguments that never change. The exit must return the unmodified
accumulator. Each slice reads the invariant arguments once from the
caller's record. The term can call other proven scalar functions.
For a tail recursion that passes its own accumulator,
each slice starts at zero and the caller adds the initial value once.
The partial sums combine with [wrapping 64-bit addition](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/int.dart#L7-L10).
A recurrence that uses a previous result to compute the next term keeps
its original order. So does a comparison of two Strings: it ends at the first
difference, and nothing then bounds its work from below to pay for a launch.

[Byte transfers](pub/dartc_runtime/lib/src/transfers.dart) use the same
scheduler. The library checks bounds and representations before lending
isolate-owned bytes. Only disjoint ranges can split. Overlap retains
[`List.setRange` semantics](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/list.dart#L811-L817) through a single
ordered transfer. On Linux the [copy](pub/dartc_linux/lib/src/memory.dart)
runs backwards when the destination starts strictly inside the source.
It reads both ends first and writes them last, which is all of a copy of at
most 96 bytes, and reads each aligned group between them completely before
writing it. `rep movsb` is not used:
some x64 processors copy several times slower with it between addresses
that differ in alignment.
External buffers stay on the calling thread. The
owner keeps both arrays alive until all slices finish. This relies on
stable storage throughout the synchronous transfer.

Almost every program copies some bytes, and few copy megabytes. So a copy whose
length only the run tells does not bring the scheduler into a program. It shares
the one that calls brought. The same holds for a loop that only copies or fills.
[A program that only moves bytes](test/parallel/moves.dart)

### Loops over shared elements

A [wide loop](#native-auto-vectorization) over long typed data also gives
[parts of its trips](pub/dartc_lowering/lib/src/divided_loops.dart) to helpers.
The one lowered loop makes both, so each part has the same lanes. A helper reads
and writes the elements in place, on these conditions:

- **No trip reaches what another writes.** The compiler proves it or the program
  tests it for each two accesses of which one writes. They are at one place or
  further apart than all trips together. Otherwise the wide loop runs on the
  calling thread, where the order of the trips keeps what overlapping views show.
- **Nothing can fail or be observed.** The way into the wide loop has done all
  tests of all its trips. What fails or is left over follows on the calling
  thread, after every part is done.
- **The memory stays.** A part has the addresses of elements, never a reference
  that the collector would have to find. The caller waits in the call, so it
  neither allocates nor collects, and each isolate has a heap of its own. So no
  other Dart code can run that reads these elements.
- **It is the heap's.** The [service](pub/dartc_runtime/lib/src/transfers.dart)
  looks for each address in the heap. C may use the memory that it lent at any
  time, so a loop over that stays on the calling thread. So do constants and
  the few elements on a frame.
- **One word comes back.** That is at most one sum of whole numbers. Each part
  starts at zero, and [wrapping addition](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/int.dart#L7-L10) gives
  the same in any order. Loops with other sums, or with two, are not divided.

The record of the job lies in the caller's frame, with the function, the number
of trips and what no trip changes. A part turns its range into addresses and
needs a small frame at most. A function that a helper may run never divides its
loops. If the pool is busy or no helper starts, the call says so before any trip
ran, and the caller's loop does all.

Each participant takes at least 2 MiB of one array, the grain of a byte transfer,
so shorter loops only compare one number. [Four MiB pay](bench/parallel.md#wide-loops)
even where the memory limits both.
[Overlap, failures and rests](test/parallel/trips.dart)

### Scheduling and lifetime

Static costs eliminate short calls and dynamic counts set useful demand. The
[runtime](pub/dartc_runtime/lib/src/threads.dart) limits that demand to the
[number that the program may have](pub/dartc/lib/src/api/options.dart) and the
[current CPU estimate](pub/dartc_runtime/lib/src/capacity.dart).
The process samples capacity at most once a second while work is available,
including the calling thread's CPU affinity on Linux. A single CPU can
time-share a helper. High load can leave all work with the caller.
A slow thread start curbs further expansion.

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

On Linux the [owner](pub/dartc_linux/lib/src/services/workers.dart) maps
a guard and a writable stack for each helper. It blocks signals across
[`clone`](https://man7.org/linux/man-pages/man2/clone.2.html), restores
its original mask on either outcome and admits the helper only on success.
The child inherits the blocked mask. It uses no host TLS or user callback
and exits only its own thread. The parent and child TID pointers name the
same word. The owner waits for the kernel to clear it with a shared futex
before unmapping the stack.

The [pool lock](pub/dartc_linux/lib/src/services/kernel.dart) uses zero for free,
one for held and two for a required wake on release. A slow acquisition
leaves the wake obligation in place for other contenders. Waiters enqueue
one-shot words under this lock, release it and wait with a private
[`futex`](https://man7.org/linux/man-pages/man2/futex.2.html). A notifier
removes each selected word and marks it ready while holding the same lock.
A waiter retests after reacquiring, including after a signal or a wake
before sleep. Its stack record stays live until removal.

### Self-hosting

dartc is a program like any other here. The seed or the official `dart` that
runs the first compiler decides nothing about the result, since that compiler
builds the same bytes as the one it makes. [Building dartc](README.md#build-dartc-from-a-checkout)

The public Dart binding can separately isolate a blocking call into the compiler
library. That boundary has no role in scheduling a batch.

[Measurements and coverage](bench/parallel.md)
