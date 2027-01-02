# dartc architecture

dartc is an ahead-of-time compiler for Dart, written in Dart. It turns a program
into an executable, or a library into an object file, a static library or a shared
library. This page tells what each stage takes, what it gives, and what always
holds between them. How a stage does its work is told in the files that this page
links to.

## The pipeline

```text
 Dart source
   │  dartc_syntax       source → syntax trees
   │  dartc_analysis     trees → declarations, types, typed bodies, errors
   │  dartc_sources      finds the libraries and has all of them checked
   ▼
 checked program
   │  dartc_frontend     typed bodies → MIR, for all functions that are reached
   ▼
 MIR and facts of the program         nothing refers to the source from here on
   │  dartc_optimize     MIR → MIR, across functions and within each
   ▼
 final MIR
   │  dartc_lowering     MIR → LIR
   │  dartc_runtime      the heap, throwing, threads and isolates, in LIR and Dart
   ▼
 LIR
   │  dartc_isa with dartc_aarch64 or dartc_x86_64
   ▼
 fragments of machine code
   │  dartc_object       sections, symbols, relocations
   │  dartc_linker with dartc_macos, dartc_linux or dartc_windows
   ▼
 executable · shared library · object · static library
```

`dartc_driver` runs all from the front end on, and `dartc_command` runs
`dartc_sources` and the driver for a command line or a request of the Dart API.

These rules hold for the whole pipeline:

- **Stages go one way.** Each takes what the one before gives and never asks it to
  run again. A stage ends because its work is done, never by a budget of time.
- **Correct code needs no optimization.** Every optimization can be left out, and
  `--no-optimize` leaves all of them out. What a later stage must know is
  stated in the MIR, not found by a pass.
- **What is not supported is refused**, with its position. No stage emits code
  that may be wrong.
- **The same input gives the same bytes**, with any number of threads, on every
  host and whichever compiler built dartc. So nothing is ordered by a hash code or
  by what was found out first.
- **The compiler knows no package.** Only the libraries of `dart:` and
  `dartc:` mean something to it, through the operations that
  [primitives.dart](pub/dartc_libraries/lib/primitives.dart) names. A [test](test/code_rules_test.dart) looks for the names of others.

## Repository layout

The root is a Pub workspace that is not published.

| Directory | What it holds |
| --- | --- |
| `pub/dartc/` | The published package: a `dartc` command that starts the compiler, functions that do, and `@Export` for C. |
| `pub/dartc_*/` | The compiler and what it links into programs. None of these packages is published. |
| `pub/tls/` | TLS in Dart alone, for any Dart program. It depends on nothing else here. The `dart:` libraries hold a copy of it, which is apart from the version that a program names. |
| `third_party/` | The Dart [language specification](third_party/language) and co19, the conformance suite, each at a fixed commit. |
| `test/` | What users see: co19, programs with their output, the command and callers in C. |
| `bench/` | Sizes, times and memory, and [the gate](bench/README.md#the-gate) that CI holds them to. |
| `fuzz/` | Generated programs that run through dartc and the official `dart`. |
| `tool/` | Builds dartc and its releases, and tells what a built file holds. |

## The packages

A package is used through its documented libraries only, and
[a test](test/support/dependencies.dart) holds the list of who may import what.
There is no cycle.

| Package | Its part | What it does not do |
| --- | --- | --- |
| `dartc` | Finds the `dartc` of its version, or downloads it, and starts it. | It contains no compiler. |
| `dartc_command` | Reads command lines, runs build hooks, writes files, and does so for a host in C. | It decides nothing about code. |
| `dartc_sources` | Finds packages and libraries, reports every static error, and keeps in a cache what it checked. | It gives no meaning to names. |
| `dartc_syntax` | Reads Dart into flat trees. | It knows no types and no other file. |
| `dartc_analysis` | Tells what names and expressions mean, evaluates constants, finds static errors. | It reads no files and makes no code. |
| `dartc_frontend` | Translates typed bodies to MIR and chooses how values are represented. | It leaves machines, addresses and registers open. |
| `dartc_ir` | Defines MIR, LIR, the SSA form of both, their packed form and their verifier. | It rewrites nothing. |
| `dartc_optimize` | Rewrites MIR to do the same with less. | It never sees LIR, the target or the source. |
| `dartc_lowering` | Translates MIR to LIR: layouts, checks, barriers and calls of the runtime. It makes loops wide. | It chooses no instructions. |
| `dartc_runtime` | Gives the functions that programs share, in LIR and in Dart. Each names what else it needs. | It holds no function that every program would have to take. |
| `dartc_libraries` | The `dart:` libraries, in Dart. On Android, clients without a certificate use `pub/tls` for secure connections. | They ask the machine through `primitives.dart` alone. |
| `dartc_isa` | What instruction sets have in common: the interface [`Isa`](pub/dartc_isa/lib/dartc_isa.dart), registers, moves, the order of blocks. | It encodes nothing. |
| `dartc_aarch64`, `dartc_x86_64` | Select and encode the instructions of one instruction set. | They know no system. |
| `dartc_object` | Sections, symbols and relocations, and the formats of objects and archives, which it also reads. It chooses what a program needs of the code of C. | It knows nothing of Dart objects. |
| `dartc_linker` | Places sections, resolves symbols, applies relocations. The interface [`Platform`](pub/dartc_linker/lib/dartc_linker.dart). | It writes no format. |
| `dartc_macos`, `dartc_linux`, `dartc_windows` | Images, entries and signatures of one system. The last two also give what a C library would. | |
| `dartc_driver` | Chooses what is compiled for which target and in what order. | It has no knowledge of an instruction set or a format. |
| `dartc_ffi` | The types of C, how each ABI passes them, and C headers. | |
| `dartc_assets`, `dartc_hooks` | Where a program finds libraries of C, and the build hooks that supply them. | |
| `dartc_packages` | Chooses versions of the packages that a program depends on, gets them, and writes the lock file and configuration. | It compiles nothing. |
| `dartc_digest` | SHA-256, for the names and signatures of what dartc writes. | |

A new instruction set implements `Isa`, and a new system implements `Platform`,
and [`SystemServices`](pub/dartc_runtime/lib/src/system.dart) if its programs link
no C library. Each gets a line in the [tables of the driver](pub/dartc_driver/lib/src/output.dart).
Besides these, [`Target`](pub/dartc/lib/src/api/target.dart) names it,
[`TargetKernel`](pub/dartc_ffi/lib/src/kernel.dart) tells what system it is like and
[`Host`](pub/dartc_runtime/lib/src/threads.dart) tells whose services it uses.

## Stage by stage

### Reading and checking

**In:** the path of a file. **Out:** a [`Program`](pub/dartc_sources/lib/src/program.dart)
without static errors, or all of its errors.

- Names, types, declarations and nodes are numbers, and what belongs to one is in
  typed arrays at that index. Two types are the same if their numbers are. So the
  garbage collector finds nothing to follow in these tables.
- The numbers depend on what is asked first. Nothing in the output may be ordered
  by them.
- [Inference](pub/dartc_analysis/lib/src/inference.dart) goes through a body once
  and packs what it finds into a [typed body](pub/dartc_analysis/lib/src/typed_body.dart).
  Every instance of the function is translated from that.
- All of a program is checked, also what nothing calls. For a package that another
  build found without errors, the [cache](pub/dartc_sources/lib/src/cache.dart)
  answers. The name of its record holds digests of the compiler and of every source
  that can matter, so a record is never out of date, only unused.

### The front end

**In:** a checked program and its entries. **Out:** a
[`MirProgram`](pub/dartc_ir/lib/program.dart): every function that is reached,
packed, and the facts that no single function tells.

- A function is built once for each [representation](pub/dartc_frontend/lib/src/representation.dart)
  of its arguments and type arguments. References share a representation. An
  [inherited method](pub/dartc_frontend/lib/src/instances.dart) that only forwards
  a call can also keep the known class of its receiver. There is at most one such
  variant per class for each representation.
- What a body knows of its arguments, such as a few possible classes, holds for all
  callers. A caller that passes something else widens that, and the body is built
  again. Facts only widen, so this ends.
- A member gets a body once the program makes an object that can be its receiver.
- The language is settled here: the order of evaluation, conversions, checks of
  types and what a missing member does are all explicit in the MIR.
- Nothing in the output refers to the source, so all that the analysis held can be
  given up before the next stage starts.

### MIR

[MIR](pub/dartc_ir/lib/mir.dart) works on the values of Dart. A function is a graph
of blocks in SSA form. A block has parameters where others have phi functions, and
its last instruction, the transfer, names the blocks that follow. Each operation
states its inputs, its results and its [effects](pub/dartc_ir/lib/src/operation.dart),
and a pass moves or removes an operation only by these.

A call with a handler ends its block, with one edge for its return and one for a
throw. So the ways of an exception are edges like all others.

[`verifyMir`](pub/dartc_ir/lib/verify.dart) checks the form after each stage in
every test, and whenever asserts are on.

### The optimizer

**In:** the functions of a program. **Out:** functions with the same observable
results, effects and exceptions, and fewer of them.

Before inlining, the driver [finds the values each isolate can make at
startup](pub/dartc_driver/lib/src/made_first.dart). A final object that starts
with zeroes and is used only to read and write scalar fields can keep those
fields directly in the isolate. It needs no initializer at startup.

The driver goes through the call graph [by levels](pub/dartc_driver/lib/src/optimizing.dart),
each after those that it calls. All functions of a level see the same bodies.

1. **Inlining** takes in what is no larger than its call, what only one call needs,
   and what lets an object stay out of the heap.
   [Which and why](pub/dartc_optimize/lib/src/busy.dart)
2. **The passes within a function** are listed in one place, the
   [table of passes](pub/dartc_optimize/lib/dartc_optimize.dart). They need only the
   function, so other isolates can run them.
3. **Functions that suspend are split** once they were seen whole, and their parts
   are optimized again.
4. **After the last level**, functions that only one call still names move to it,
   those that nothing names go, and loops get the form that lowering expects.
   For functions reached only by direct calls, all callers can agree to
   [drop unused or constant arguments](pub/dartc_optimize/lib/src/parameters.dart).
   Entries that workers may need keep their arguments.

A pass finds computations by what the values are, never by how or in which package
they are written. Some have [an instruction of their own](#arithmetic-with-an-instruction-of-its-own).

Inlining runs on the isolate of the compiler alone, since it reads the whole
program. The goal is to divide it as well.

### Lowering

**In:** one MIR function, the layouts and the target. **Out:** one LIR function.

- [LIR](pub/dartc_ir/lib/lir.dart) works on machine words, in the same SSA form.
  Every load, check, barrier and call of the runtime is an operation of its own.
- A function is lowered on its own, so functions are divided among isolates and put
  back in the order of their declaration.
- A value that is a reference stays marked as one. From that come the maps of the
  frames in which the collector finds its roots.
- [Loops over elements](pub/dartc_lowering/lib/src/widen.dart) are made wide here,
  where widths and addresses are known and still the same for every target. The
  original loop stays behind the wide one. It does the rest, and any failure comes
  from it.

### Machine code

**In:** one LIR function. **Out:** a `Fragment`: bytes, relocations by symbol, the
maps of its frames and how a throw leaves it.

- The backend tells which registers each instruction reads, writes and needs.
  [Allocation](pub/dartc_isa/lib/allocation.dart) is a linear scan that all
  instruction sets share. If registers run out, it first
  [chooses the values](pub/dartc_isa/lib/src/spills.dart) for the frame from the
  whole function and then starts again without them.
- Values are passed between Dart functions in the registers of the C convention, a
  record as its fields.
- Positions in a fragment are final. Growing a jump moves the maps along with the
  code.

### Objects and images

**In:** fragments, constants and tables. **Out:** a file.

- Before linking, everything is a section, a symbol or a relocation. A writer needs
  to know nothing of classes, tables or the runtime.
- Only what the entries reach is in the file. In an executable, functions with
  the same bytes, relocations and maps are one, unless something takes the address
  of one.
- Dispatch tables [share the gaps between their entries](pub/dartc_object/lib/src/pack.dart).
  Placing wide tables earlier can leave room for dense ones. The smaller layout wins.
- Executables and shared libraries need no other linker. For objects and static
  libraries, the linker of the host does the rest.
- A file takes its place by a rename when it is complete.

### Building again

`dartc run --watch` builds a program again by a
[way of its own](pub/dartc_driver/lib/src/rebuilding.dart). The code of each function
follows only from what the declarations that it uses look like from outside, never
from the body of another function or from what only the whole program tells. So code
stays right when other bodies change, and it is slower than that of `dartc build`.

- A source that is the same has the same tree. Names and types are found out again.
- If nothing looks different from outside, only the functions of the library that
  changed are [translated again](pub/dartc_frontend/lib/src/partial.dart), or else
  those of all libraries that can see it.
- Code that chooses among the classes of the program is made at the end, and notes
  what it asked. Only what asked about a class, a function or a type that is new is
  made again.
- Classes, constants and tables [keep their numbers](pub/dartc_frontend/lib/src/numbering.dart)
  by their names. A class whose objects look different is a new one.
- On Linux x64 a program has [room behind its code](pub/dartc_driver/lib/src/linked_base.dart).
  Functions that are not as they were get a place there, and what names them is led
  there. Each program is made anew from the last one that was linked whole, so nothing
  adds up. Other systems link all code again.
- What needs more than that, such as the first isolate of a program, starts again from
  the whole program.
- There, all that the next build needs lies in the cache of dartc as a
  [copy of the objects](pub/dartc_libraries/lib/isolate/snapshot.dart). The isolate
  that built the whole program ends and another one reads them, and so does the next
  process that runs the program with `--watch`.

## Values and memory

### General Dart values

What the static type tells decides how a value is held. An `int`, a `double` or a
`bool` is one machine word, a nullable number is two, a record is its fields, and
any other object is a reference, with zero for null. Only where the type leaves it
open is a value one general word:

| Word | Meaning |
| --- | --- |
| 0 | null |
| 2 or 6 | false or true |
| Odd | The integer `n` as `2*n + 1`, for `-2^62 <= n < 2^62` |
| Any other multiple of eight | An object with a class tag. Larger integers and doubles have one. |

[Conversions](pub/dartc_frontend/lib/src/conversions.dart) between these are
operations of the MIR. A class tag is an index into the tables that choose a member,
and [related classes](pub/dartc_frontend/lib/src/tags.dart) have tags in a row, so a
test for a type is mostly a test for a range.

### Lists

Lists, sets and maps are [Dart classes](pub/dartc_libraries/lib/core/list.dart)
over a storage whose slots have the representation of the element type. A list alone
owns its storage, so growing can replace it. A `for` loop over a list of the
libraries reads it by an index, and an iterator is asked for only where another
class can come.

### The heap

- **What a frame names never moves,** and neither does the memory behind typed
  data. A loop can keep the address of an element, and C can use the memory that
  it was lent.
- **New objects move once, in large programs.** They go into
  [chunks](pub/dartc_runtime/lib/src/chunks.dart) of 32 KB. A collection moves
  what lives there to the old objects, so most chunks are empty again at once.
  Where most new objects live for a while and then die, as in a cache, or where
  each collection reads more old objects again than there are new ones, copies are
  in vain. New objects then go between those that stay, until that has changed. They
  also do where those lie so far apart that the heap, though it has enough free
  space, would have to grow by more than an eighth for chunks. The code for
  chunks takes about 4 KB, so programs with less than 128 KB of code always do
  that.
- **[Marking](pub/dartc_runtime/lib/dart/marking.dart) is precise for what the maps
  name.** At each call that can collect,
  every live reference is in the frame, at a place that the
  [table of frames](pub/dartc_runtime/lib/src/frames.dart) gives for the return
  address.
- **Two ages.** An object that survives counts as old. A store into one goes through
  the [barrier](pub/dartc_runtime/lib/dart/barrier.dart), so that most collections
  look only at new objects and at old ones that changed.
- **Each isolate has a heap of its own.** No object is in two. Several threads can
  [mark](pub/dartc_runtime/lib/dart/tracing.dart) one large heap.
- **A program without objects has no heap,** no collector and no maps.

### The runtime in Dart

What is made for each program, as the collector of a small one, is written in LIR,
instruction by instruction. Most [other functions](pub/dartc_runtime/lib/dart/runtime.dart)
of the runtime are in Dart, which works on
addresses with the primitives of the libraries. The build of dartc
[compiles](pub/dartc_driver/lib/src/runtime_code.dart) those for every target and
packs the machine code into the compiler, which has only to choose places for it
in a program. The build refuses one that could throw, make an object by itself or
need an address after a collection. A dartc that runs from its checkout compiles them when
a program needs them. Both kinds find the words of the heap in
[one file](pub/dartc_runtime/lib/src/heap_words.dart).

### Throwing

Nothing runs at a call because it has a handler. A throw looks for the return
addresses of the frames in a [table](pub/dartc_runtime/lib/src/unwinding.dart), from
the innermost outwards. An exception never crosses a frame of C. A stack trace is
recorded only in a program that reads one, or that `dartc run` or `dartc test`
builds. Such a program also reports an uncaught error with its trace, though from
`dartc build` a failed cast or null check may only have its text. A frame names its
function.

Programs that `dartc run` and `dartc test` build also tell the source and line of
each call. Each call keeps the line that it was written on, also where its function becomes part of another one, and a
[table](pub/dartc_driver/lib/src/call_lines.dart) has them by the address that a
call returns to. So code that differs only in its lines is not shared. The last call
of a function [keeps its frame](pub/dartc_optimize/lib/src/last_calls.dart) instead
of becoming a jump, unless such calls can go round, which would take stack without
end. All of this is known before the first function is translated, so any other
program carries no lines at all.

`dartc build -S` writes the lines to a [DWARF file](pub/dartc_object/lib/dwarf.dart)
instead. There they are only noted: they change no code, and where equal code becomes
one, its calls have the lines of all its places. DWARF can only tell one of them, so
a section of its own has the rest, for
[`dartc symbolize`](pub/dartc_driver/lib/src/symbolize.dart). Traces tell how far each
call is from the start of the code, and the file counts from there too, so it does not
matter how a system lays out or loads the program.

What made an `async` body go on after a wait is the event loop, so there a trace
with lines goes on with the bodies that wait for it instead. They are
[found from its future](pub/dartc_libraries/lib/async/callers.dart), by the newest
that listens to each one, and each keeps the line where it stopped in the word
that says where that was. A wait only notes which body goes on. The source that
does all this is [not even read](pub/dartc_sources/lib/src/standard.dart) for any
other program.

An exhausted stack ends the isolate, and
[no handler runs](https://github.com/medz/dartc/issues/424).

## Arithmetic with an instruction of its own

The optimizer finds these computations in plain Dart, in any package:

| What the code computes | x64 | ARM64 |
| --- | --- | --- |
| [The upper 64 bits of a product](pub/dartc_optimize/lib/src/products.dart) of 128, from the products of the halves of its factors | `MUL`, or `IMUL` with signs | `UMULH`, `SMULH` |
| The lower 64 bits, put together from the same products | `IMUL`, or the `MUL` above | `MUL` |
| [Which of two words is less](pub/dartc_optimize/lib/src/carries.dart) without signs, and so what a sum carries | `CMP`, `ADC` | `CMP`, `CINC` or `ADC` |
| [Two shifts](pub/dartc_optimize/lib/src/values.dart) that turn a word of 32 bits | `ROR` | `ROR` |
| [A round of the cipher AES](pub/dartc_optimize/lib/src/cipher_rounds.dart), from tables or bit by bit, for one block or several at once | `AESENC`, `AESENCLAST` | `AESE`, `AESMC` |
| [A product of two polynomials](pub/dartc_optimize/lib/src/polynomials.dart) over the field of two elements modulo a third one of degree 128, as in GHASH | `PCLMULQDQ` | `PMULL`, `PMULL2` |

A function for the upper word can look like this:

```dart
int multiplyHigh(int a, int b) {
  final x = a & 0xffffffff, y = a >>> 32, u = b & 0xffffffff, v = b >>> 32;
  final middle = y * u + (x * u >>> 32);
  final other = x * v + (middle & 0xffffffff);
  return y * v + (middle >>> 32) + (other >>> 32);
}
```

Dart compares ints with their signs. Code that needs the order without them, as for
the carry of a sum `s` of `a` and `b`, turns the highest bit of both first:

```dart
const lowest = -0x8000000000000000;
if (s ^ lowest < a ^ lowest) high++;
```

The last two are found by what each bit of the result is, whatever computes it. For
that, the optimizer [writes each bit](pub/dartc_optimize/lib/src/bit_values.dart) as
an exclusive or of terms, in the only way there is. A term is a function of one
byte, or the product of two bits. It follows calls, constant tables and loops with
a known number of trips. What it would put in place is written out in the same way,
and taken only if every bit is equal. A processor may lack these instructions, so
the function holds what it was before too, and
[asks](pub/dartc_ir/lib/ssa.dart) at its start. The answer never depends on
the data. Programs for macOS and iOS do not ask, since every processor there has them.
A program that has neither computation is the same byte for byte.

Code in another form is right too, and only slower. [Test](test/instructions_test.dart)

## Native parallelism

A program uses several threads by itself where nobody can observe it. Three kinds
of work qualify:

| Work | Condition |
| --- | --- |
| [Calls next to each other](pub/dartc_optimize/lib/src/parallel.dart) and [counted sums](pub/dartc_optimize/lib/src/reductions.dart) | They end, cannot throw, touch no object and have no effect. |
| [Wide loops](pub/dartc_lowering/lib/src/divided_loops.dart) over long typed data | No trip reaches what another writes, and all tests are done before. |
| [Moving bytes](pub/dartc_runtime/lib/src/transfers.dart) | The ranges do not overlap. |

- Everything else stays in order on the thread that runs it: an effect, a possible
  exception or a call that nobody knows ends the group.
- A helper never touches the heap. It gets numbers, or addresses of elements that
  the caller keeps alive, and the caller waits until all are done.
- The [pool](pub/dartc_runtime/lib/dart/threads.dart) has no more threads than the work,
  the free processors and `--threads` allow. The caller always works too, and does
  all alone if no helper starts.
- A function that has to do [without the heap](pub/dartc_driver/lib/src/heapless.dart)
  stays on the thread that calls it.
- A [thread that the program starts](pub/dartc_runtime/lib/dart/program_threads.dart)
  has no isolate, so nothing catches there. It runs [copies](pub/dartc_driver/lib/src/thread_failures.dart)
  of the functions that can fail, which end the process instead.
- A program without such work has no code for threads.

[Measurements](bench/parallel.md)

## Programs and their system

### Linux programs without imports

A program for Linux that opens no library starts from the kernel and imports
nothing. What the runtime asks of a system by the name of a C function comes from
[dartc_linux](pub/dartc_linux/lib/services.dart), as functions in LIR, and only those
that the program reaches. Windows programs do the same with the
[public API of Windows](pub/dartc_windows/lib/services.dart). Those for macOS use
libSystem, since the kernel of macOS has no stable interface.

### Calls between Dart and C

`dartc_ffi` tells where each ABI passes a value, and the front end and lowering make
calls in both directions from that. A call of C notes the frame of its caller, so the
collector goes on behind the frames of C. An exported library has one heap and one
lock, and C holds no Dart reference that the collector would have to find.

### Isolates

An isolate is a thread with its own heap and variables. A message is
[copied](pub/dartc_libraries/lib/isolate) into the mailbox of the receiver, which
makes its own objects of it. The [event loop](pub/dartc_libraries/lib/event_loop.dart)
is Dart code, and only a program that schedules something has it.

### Features loaded while a program runs

With `--split`, what a program imports deferred goes to files of its own.
[The driver](pub/dartc_driver/lib/src/features.dart) follows the machine code from
`main` and leaves the functions of these libraries out of the executable. Each file
is linked for a place that the executable keeps free, so a call between them is a
direct one. A file names the build that it belongs to, and any other is refused with
a `DeferredLoadException`. The heap, all variables and the runtime stay in the
executable.
