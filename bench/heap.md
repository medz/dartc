# Shared heap

## Caller changes

The [heap contract](../ARCHITECTURE.md#heap-and-collection) applies to
both frame types. The following callers under `src/lib/src` now use the
[driver](../pub/dartc_driver/lib/src/managed.dart). The established
`src/lib/native.dart` driver export exposes `HeapEntry` and `ManagedHeap`
by their public names. It defines no new operation. `src/lib/emit.dart`
drops `StackMap` and `src/lib/lower.dart` drops `classTableSymbol`.

| Callers | What they use |
| --- | --- |
| `driver/compile.dart`, `emit/code.dart`, `emit/emit.dart` | `ProgramAssembly` receives the `BridgeCompiler` that declares the fixed word calls. Its `finish` selects reachable bodies and services and lays out the final image for executables and libraries. |
| `emit/function.dart`, `emit/support.dart` | `ProgramAssembly.call` emits the direct transfer. Source and exception tables and `ManagedFrame.safepoint` use the offset immediately after the call. `ProgramAssembly.frame` takes the frame dimensions and save offsets once per function. |
| `translate/program.dart`, `translate/function_table.dart`, `translate/classes.dart`, `hir/class.dart`, `hir/module.dart`, `optimize/calls.dart`, `optimize/optimize.dart` | The bridge supplies `classTags`, `imports`, `BridgeEffects.require` and `stores`. Keep imported entry points and constructed classes reachable. A field that SSA writes has no closed set of stores in the other compiler. |
| `lower/dispatch.dart`, `lower/function.dart`, `lower/boxes.dart` | `ManagedHeap.format` gives field, header and inline offsets. `HeapEntry.allocation` selects a direct call for fixed or variable storage. Reference stores use `rememberOwner`. |
| `lower/statics.dart`, `lower/lower.dart`, `lir/module.dart` | `ManagedHeap.forCalls` and `describeClass` supply the root range, suspended frame, class plans and isolate storage used by the linked calls. Static objects use the same format. |
| `heap/machine.dart`, `hir/machine.dart`, `lower/machine.dart`, `lower/system.dart`, `translate/entry.dart` | Existing intrinsic dispatch uses `HeapEntry` declarations. Each `HeapCall` specifies its word count and a single result kind, either none, scalar or managed reference. Shutdown calls `closeResources` when required. |
| `lower/lower.dart`, `lower/system.dart`, `lower/runtime.dart`, `native.dart` | Linux command entry passes the result of the driver's `linuxMainStack` to the existing guard. The reserve is unchanged. |
| `lower/exports.dart`, `lower/isolates.dart`, `lower/native_api.dart` | These three other guard callers supply their own existing thread stack queries directly. |

In `lowerProgram`, the symbol set previously local to `_externals` is
also an input to `_data`. Include a direct call at the end of an invoking
block as well as an ordinary instruction. Pass the names and
`statics.describe` to `ManagedHeap.forCalls`. The driver decides whether
any reached service or shared class needs storage. It supplies the bytes
and the descriptors for that same heap. Isolate startup needs the isolated
data list at this point. After `_finishIsolates`, `_externals` adds the
names from just the appended functions. The other data declarations
continue to belong to their existing callers. The Linux stack query
feeds `setStackLimit` at the existing command entry, with the same reserve.

In `_withoutUnused` keep the original entry roots. A reached call from
`_Dispatch` passes `instantiate` and `need` to `BridgeEffects.require`.
Only its reached SSA callee can establish the additional dependencies
there. Once retained, imports have callable addresses and the other
optimizations treat them as external entries. This keeps a callable
body from being specialized to just its local callers.

The SDK callers under `src/sdk/native` keep the existing machine-intrinsic
route. They have no allocator, trace loop or private copy of the format.

| Callers | Operations |
| --- | --- |
| `_internal/internal.dart`, `core/strings.dart`, `typed_data/storage.dart` | `inlineStart` for byte addressing |
| `core/objects.dart`, `core/traces.dart` | `objectHash` and `frameInfo` |
| `isolate/copies.dart` | `containsObject`, `instanceBytes`, `edgeCount`, `edgeOffset`, `weakOffset`, `selfContainedMessage`, `attachment`, `clonePayload` and `rememberOwner` for message transfer |
| `_internal/finalizers.dart`, `isolate/handles.dart`, `isolate/spawning.dart` | `watchNative`, `chargeExternal`, `takeCollected`, `inFinalizer`, `closeResources` and `disposeArena` |

In `isolate/copies.dart`, `_refusal` queries `attachment`. The fast copy
test in `_insideCopy` asks `selfContainedMessage`. The existing edge loop
now takes its count and offsets from `edgeCount` and `edgeOffset`.
The encoder requests strong edges and uses `weakOffset` for the optional
fields it records separately. `containsObject` handles membership and
`instanceBytes` gives the extent. `_decodeObjects` obtains each instance
from `clonePayload`, then `_connect` asks for all edges and reports the
receiver of a store to `rememberOwner`. This removes local layout reads,
payload allocation and the second enumeration of reference fields.
No message transfer decides how to mark or reclaim a heap object.

Deleted `blocks.dart`, `cells.dart`, `collector.dart`, `finalizers.dart`,
`heap_state.dart`, `pending.dart`, `sweep.dart` and `weak.dart` under
`src/lib/src/heap`, the object constants in `layout.dart` and the stack-map
reader in `returns.dart`. Also removed the old map writer, allocation
instruction and its translation, verification, rewriting, register hints
and printing. `translate/runtime_needs.dart` drops `addAllocation` and its
lookups for `allocate` and `remember`. The SDK's collector links are gone.
The return lookup for unwinding, source positions, type tests, arithmetic
and unrelated machine operations stay with their callers.

## Native comparisons

Run the [native reference procedure](README.md#native-references) separately
on macOS ARM64, Linux ARM64 and Linux x64. Build both compilers from the
named commits using the same released seed. From the candidate checkout run

```sh
dart test --tags native -r expanded
dart run tool/heap_bench.dart "$base" build/dartc-before build/dartc
```

The manual [CI job](../.github/workflows/ci.yml) runs these checks with
`parallel` and `heap` selected and `parallel_base` set to the base commit.
It also exercises parallel, serial and fixed worker counts and reports
compiler builds. Choose 12 self-build rounds. Each compiler recompiles
its own checkout with the same `tool/build.dart` driver. Each output must
match its input compiler. A separate run builds the same source with both
compilers and checks that the parallel and serial compilers agree.
Choose two revisions supporting `--only-ssa`. The tool checks the strict
build separately for each revision, including the refusals for applications
that need code from the existing compiler.

Select `ssa_programs` or pass `--ssa-programs` to compare only complete SSA
executables. The runner requires the historical programs, object workloads,
short and retained lists and independent scalar work to use SSA. It compares
the default and strict SHA-256 digests before timing. Mixed executables
still run against their independent answers and call contracts. They do not
contribute SSA performance records.

For native references, select only `heap` or append `--references` to
the command above. This runs all eight shared heap comparisons per host,
plus the [historical controls](history.md), the 2,000-list input and
[three object programs](structures.md) at one and 64 repetitions. Every
comparison emits its own receipt. The full run also covers the application
suite, SDK measurements, parallel ownership and compiler self-builds.

* [Short-lived lists](lists.md) repeats 1,000 nodes 40,000 times, with the
  same two native controls as the original three comparisons. Each new
  list dies after summing. Both controls reuse the same mapped store.
  Dart still handles an initially unmapped heap and a general length.
* [Retained objects](programs/kept.dart) keeps 1,001 slots. A round replaces
  each list with 40 new nodes before it reads any list. Repeat 300 times.
  The caller and the kernel must keep all published lists live. Every store
  into a slot that was marked old must remember it. Expect `246246000`.
* [Mixed calls](../test/crossing/publish.dart) makes 40,000 calls from
  `main` into SSA `install`. It calls SSA `build` with 1,001 nodes, calls
  the existing compiler's `publish` to update the slot and return its token,
  and returns to `main`. Each round verifies identity and calls SSA `sum`.
  The previous list remains reachable until replacement. Expect `20060080000`.
* [The Linux loop](linux.md#measurements) uses the object fixture at 20,000
  and 2,000,000 iterations. Its SSA entries include `area`, `side`, `larger`,
  `second` and `link`. The latter performs a reference store. The [two controls](heap_calls.md)
  keep all five calls and the store. Both sizes use the same kernel.
  The tool rebuilds each mixed input with `SsaExecutableContract` on the host
  and checks the program bytes against the CLI result before timing.

The [native clock](heap_calls.md) records fork through wait4 and resident
bytes for each member of the rotation. This is the interval used by the
original Linux mixed loop. The original list comparison included launching
the timer from Dart, so compare each candidate with the baseline and
controls from its own run.

### Raw observations

With `--ssa-programs`, a revision comparison requires strict SSA images
at both revisions, each identical to its own default image. A mixed
baseline still runs the output check. When only the new revision supports
the whole command, compare it directly with C, assembly and the SDK.
Mixed callers retain their ownership, edge and worker checks.

Set `DARTC_BENCH_LOG` to a fresh JSON Lines file to retain each sample.
CI uploads it with the logs for each native host and commit. For each
round, `order` lists the indices into `arms`. The nanoseconds and resident
bytes in each arm remain in round order. Successive rounds reverse the
order within pairs. Compiler commands and compiled programs have separate
series. The native compiler measurements use the requested number of
rounds for both inputs, with a warmup and a duplicate baseline in each.
In `same-entry` both compilers build the candidate's generated entry
with symbols. Check the previous compiler against its first output and
the candidate against the image made by the serial compiler. In `self`
the same build driver builds each revision from its own checkout and
compares the result with the compiler it ran. Keep their sizes separate.
Work is the stated iteration count or one complete invocation
when a program has no uniform unit of repetition.

Each native comparison starts with 16 launches per arm (`native`).
When the C comparison is inconclusive, measure 16 new batches
(`extended`). Choose the smallest whole number of eight-round rotations
that gives the fastest arm at least 1.2 s per batch at its initial
median. Keep the input fixed. Every launch starts a fresh process and
checks its answer. For each batch report elapsed time per launch and
maximum RSS. Apply the same spread and C control test to those 16
independent batches. Report both tables and all the individual launches.
The receipt and hot-path calculation use medians over all individual
launches, including the first 16. An unresolved result stays open.

`SsaExecutableContract.onHeap` reports the exact state, layout and
stack-map bytes supplied to the linker, before section padding. The
contracted build must reproduce the timed image byte for byte. These
sizes exclude pages the allocator maps at run time. The scalar control
must report zero for all three.

The C and assembly controls below and in [mixed calls](heap_calls.md)
use a separate mark array. Keep their own allocation policy and barrier
when comparing against the barrier flag and color in the object header.
Object counts, live roots, writes and the duty to remember each old owner
are common to the programs. Record any resulting difference in collection
frequency and resident bytes.

### Expected outputs

[answers.dart](answers.dart) counts nodes and primes and composes the
integer recurrence by squaring modulo 2³¹. [heap_bench.dart](../tool/heap_bench.dart)
sums slot contents, changes of identity and the area at each coordinate. Check each image against the answer before timing it. Agreement
between revisions alone cannot establish correctness.

Two larger inputs are fixed by the workspace lockfile. For `dart_style`
concatenate its library files in path order. They are formatted except for
constructor calls that fit on a line by themselves but overflow with the
next method. For `markdown` render the changelog as CommonMark and add the
heading identifiers, links in parentheses and the final newline. From the
repository root this independent calculation uses Python 3 with
`markdown-it-py==3.0.0`. It takes no compiler output as input.

```python
from pathlib import Path
import hashlib, json, re
style=Path(next(p['rootUri'] for p in json.loads(Path('.dart_tool/package_config.json').read_text())['packages'] if p['name']=='dart_style').replace('file://',''))
from markdown_it import MarkdownIt
md=(style/'CHANGELOG.md').read_text()
renderer=MarkdownIt('commonmark')
counts={}
def tag(m):
 anchor=re.sub(r'[^a-z0-9 -]','',re.sub('<[^>]*>', '',m[2]).lower()).replace(' ','-')
 counts[anchor]=i=counts.get(anchor,0)+1
 if i>1:anchor+=f'-{i}'
 return f'<h{m[1]} id="{anchor}">{m[2]}</h{m[1]}>'
expected=re.sub(r'<h(\d)>(.*?)</h\1>',tag,renderer.render(md))+'\n'
expected=re.sub(r'(?<!["\w>])(https?://[\w./-]+)(?=\))',r'<a href="\1">\1</a>',expected)
styleText=''.join(p.read_text()for p in sorted((style/'lib').rglob('*.dart')))
pattern=r'^( *)(var \w+ = \w+\()\n *(.*\)),\n *\)(\..*;)$'
def collapse(m):
 line=m[1]+m[2]+m[3]+')'
 if len(line)<=80 and len(line+m[4])>80:
  return line+'\n'+m[1]+'    '+m[4]
 return m[0]
styled=re.sub(pattern,collapse,styleText,flags=re.M)
for text in (styleText, styled, md, expected):
    print(hashlib.sha256(text.encode()).hexdigest())
```

| Application | SHA-256 of UTF-8 input | SHA-256 of expected stdout |
| --- | --- | --- |
| dart_style | `d2fa7164c9e2620a3d0069f51f089fc69dc515917435231019372a08d6bbf908` | `0ec61f26b6236878e8ececa35268d3d94cce96d2cb3bfcd2f38ac71fce2c0c07` |
| markdown | `4ce98bce6eff252a40301422457a4d74046879e37bdfb87110de4a77d8876031` | `6e906657b228153296009c865a196c319803c1c51cc27b4360d9080f6eb76ad7` |

### SDK measurements

With `--ssa-programs`, compare both dartc revisions and `dart compile exe`
on the same source and host. Record the input digest and the independent
answer digest. Check `--only-ssa --report-backend` on every dartc build.
If the old compiler refuses the program, record the diagnostic and omit
its timing. After one warmup rotate twelve builds, including a duplicate
of the current compiler. Measure wall time and peak RSS for the whole
command. Report compiler self-builds separately.

The SDK is used only for black-box performance. Rotate sixteen executions
of the current products, measuring time, throughput in outer rounds
per second, peak RSS and text and linked bytes. Text is the native file's
`__text` or `.text` section as reported by `size`.

A launch failure has no throughput. If the SDK program cannot complete
the recursive short-list benchmark, the runner preserves its exit status
and measures a separate source for both compilers that groups 1,000
rounds at a time. Total lists and nodes remain the same. The original
Dart program still runs against both native controls.

When a recursive resource caller exits unsuccessfully, also measure both
compilers on a separate iterative caller. It passes the same finalizer,
visits the same IDs in descending order and leaves the witness live
through the last operation. Report this pair under its own source name.
The recursive row keeps its exit status and has no SDK timing.

### Parallel and repeated calls

The worker probe checks the CLI images for `values`, `ownership`,
`observations` and `heap` against the API with named bodies and call
directions. It runs each under
`--parallel=0`, `--parallel=auto` and `--parallel=1,none`. The
[CPU observer](../test/parallel/observe.c) reports a lower bound for
overlap between scalar calls while the caller keeps references. It
requires the allocation, store and weak processing controls to finish
with no joins. A separate ordinary and strict executable calls the same
weak key constructor and callback body. A second [strict caller](../test/collection/properties.dart)
passes two Expandos through a call and returns a weak reference. A
write through the conditional value must be visible through the weak
handle (41). Replacing the first property yields 23 and removing it
leaves the other key's 41, giving `41 * 10000 + 23 * 100 + 41`.
The [closed finalizer caller](../test/collection/events.dart) detaches
two registrations by identity. An optional callback can see only the
surviving token after the main event completes. The owner holds the
attachment across the same independent sums as the native callback.
The command prints 7 + 5 + twice the argument, giving 24 or 120000012.
Check the latter under all three worker policies, including real overlap.
Custom zones and native-library calls also run in mixed callers.
The [resource commands](lifetimes.md) keep the same scalar pair next
to native registrations and exercise both isolated and nested detaches.
The [factory caller](../test/parallel/products.dart) permits a join
when a field read leaves no observable address. Passing that address
through a call in [the serial control](../test/parallel/serial.dart)
keeps the allocation on the owner.
Timings use no probe.

In a second run the tool multiplies the outer count by sixteen in the
temporary Dart source and in the common C caller. Neither kernel changes.
Each round contributes the same integer to stdout, including the write
count of the mixed program. Check that the result scales exactly. Both
sizes get the full rotation with a second copy of C. Subtract the first
median from the second and divide by the additional rounds for the cost
of repeating the hot work. This cancels fixed startup and setup in the
estimate. Collections, barriers, checks and calls stay in that cost.
The two original medians and spreads remain visible.

The two controls below share a caller, a mark table, a work stack, slots and
a token. The hot functions initialize and traverse actual nodes. Both variants
fill a bounded run in return order, keeping a partial head across refill.
The caller knows its roots directly. Dart has to find them in frame maps.
A C build also has a system startup and a C library. Text and final file
size account for those costs separately. The collector can discard short
runs that cannot serve a complete request here, as every refill after the
initial slots has the same width. General Dart callers can reuse smaller
runs. There is no setup thread or worker in any of these controls.

```sh
# Extract the named sources below into a temporary directory.
# Add -DMIXED to both commands for the mixed call workload.
clang -O2 -g0 -fwrapv caller.c kernel.c -o c
clang -O2 -g0 -fwrapv caller.c "$arch.S" -o assembly
```

### Common layout

```c cells.h
#include <stdint.h>
typedef struct Cell Cell;
struct Cell { uintptr_t tag; union { uint64_t value; Cell *next; } u; Cell *link; };
typedef struct {
  uint8_t *cursor, *limit, *base, *marks;
  Cell **top;
} Heap;

#ifdef MIXED
Cell *publish(Cell *, Cell *, Cell *);
Cell *install(Heap *, Cell *, uint64_t, Cell *);
#else
void install(Heap *, Cell *, uint64_t);
#endif
```

### Caller, root set and reclamation

```c caller.c
#include "cells.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

extern uint64_t sum(Cell *);
enum { chunk = 65536, line = 128, granule = 16 };
static const size_t reserve = (size_t)1 << 33;
static Heap h;
static Cell **bottom, *first, *token;
static uint8_t *lines, *end;
static size_t occupied, budget = chunk, threshold;
#ifdef MIXED
static size_t spent;
#endif

static uint8_t *mark(Cell *p) {
  return h.marks + ((uint8_t *)p - h.base) / granule;
}
static void visit(Cell *p) {
  if (p && !*mark(p)) { *mark(p) = 1; *h.top++ = p; }
}
static void cover(uint8_t *p) {
  uint8_t *m = lines - (p - h.base) / line;
  *m = 1;
}
static void hole(uint8_t *p) {
  while (p < end && lines[-((p - h.base) / line)]) p += line;
  h.cursor = p;
  while (p < end && !lines[-((p - h.base) / line)]) p += line;
  h.limit = p;
#ifdef MIXED
  spent += h.limit - h.cursor;
#endif
}
static void collect(Cell *partial) {
  size_t extent = end - h.base;
#ifdef MIXED
  if (threshold > spent / 8) threshold -= spent / 8;
  else threshold = 0;
  spent = 0;
#else
  size_t before = occupied;
#endif
  int full = occupied >= threshold;
  if (full) {
    memset(h.marks - extent / line, 0, extent / line + extent / granule);
    occupied = 0;
    h.top = bottom;
  }
  visit(first);
  visit(token);
  visit(partial);
  while (h.top != bottom) {
    Cell *p = *--h.top;
    if (*mark(p) == 2) *mark(p) = 1;
    else {
      occupied += sizeof(Cell);
      cover((uint8_t *)p);
      cover((uint8_t *)(p + 1) - 1);
    }
    if (p->tag == 2) visit(p->u.next);
    visit(p->link);
  }
  if (full) threshold = 2 * occupied;
#ifdef MIXED
  size_t cap = occupied / granule + 8 * chunk;
  budget += 8 * occupied;
  if (budget > cap) budget = cap;
#else
  if (occupied > before && 8 * (occupied - before) > budget)
    budget = 8 * (occupied - before);
#endif
  size_t need = (occupied + budget + chunk - 1) / chunk * chunk;
  if (need > reserve) need = reserve;
  if (need > extent) end = h.base + need;
  hole(h.base);
}
void refill(Cell *partial, size_t bytes) {
  int collected = 0;
  while ((size_t)(h.limit - h.cursor) < bytes) {
    if (h.limit < end) hole(h.limit);
#ifdef MIXED
    else if (!collected && spent >= budget)
#else
    else if (!collected)
#endif
    { collect(partial); collected = 1; }
    else {
      if ((size_t)(end - h.base) >= reserve) abort();
#ifdef MIXED
      h.cursor = end;
      spent += chunk;
#endif
      h.limit = end += chunk;
    }
  }
}
#ifdef MIXED
Cell *publish(Cell *slot, Cell *head, Cell *proof) {
  slot->u.value++;
  slot->link = head;
  uint8_t *m = mark(slot);
  if (*m == 1) { *m = 2; *h.top++ = slot; }
  return head ? proof : NULL;
}
#else
static uint64_t round_trip(Cell *slot, uint64_t n) {
  if (!slot) return 0;
  install(&h, slot, n);
  uint64_t rest = round_trip(slot->u.next, n);
  return rest + sum(slot->link);
}
#endif
int main(void) {
  h.base = mmap(NULL, 2 * reserve + reserve / line + reserve / granule,
      PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (h.base == MAP_FAILED) return 1;
  h.cursor = h.base;
  h.limit = end = h.base + chunk;
  h.marks = h.base + reserve + reserve / line;
  lines = h.marks - 1;
  h.top = bottom = (Cell **)(h.marks + reserve / granule);
  uint64_t result = 0;
#ifdef MIXED
  spent = chunk;
  first = (Cell *)h.cursor;
  *first = (Cell){3, {.value = 0}, NULL};
  token = first + 1;
  *token = (Cell){1, {.value = UINT64_MAX}, NULL};
  h.cursor += 2 * sizeof(Cell);
  for (int i = 0; i < 40000; i++) {
    if (install(&h, first, 1001, token) != token) abort();
    result += sum(first->link);
  }
  result += first->u.value;
#else
  for (int i = 0; i <= 1000; i++) {
    if ((size_t)(h.limit - h.cursor) < sizeof(Cell)) refill(NULL, sizeof(Cell));
    Cell *s = (Cell *)h.cursor;
    h.cursor += sizeof(Cell);
    *s = (Cell){2, {.next = first}, NULL};
    first = s;
  }
  for (int i = 0; i < 300; i++) result += round_trip(first, 40);
#endif
  printf("%llu\n", (unsigned long long)result);
  return 0;
}
```

### C construction, stores and traversal

```c kernel.c
#include "cells.h"
#include <stddef.h>
extern void refill(Cell *, size_t);

#ifdef MIXED
Cell *install(Heap *h, Cell *slot, uint64_t n, Cell *proof) {
#else
void install(Heap *h, Cell *slot, uint64_t n) {
#endif
  Cell *head = 0;
  uint64_t i = 0;
  while (i < n) {
    uint64_t count = n - i;
    if (count > 65536 / sizeof(Cell)) count = 65536 / sizeof(Cell);
    const size_t bytes = count * sizeof(Cell);
    if ((size_t)(h->limit - h->cursor) < bytes) refill(head, bytes);
    Cell *p = (Cell *)h->cursor;
    h->cursor += bytes;
    uint64_t until = i + count;
    do {
      *p = (Cell){1, {.value = ++i}, head};
      head = p++;
    } while (i != until);
  }
#ifdef MIXED
  return publish(slot, head, proof);
#else
  slot->link = head;
  uint8_t *m = h->marks + ((uint8_t *)slot - h->base) / 16;
  if (*m == 1) { *m = 2; *h->top++ = slot; }
#endif
}
uint64_t sum(Cell *node) {
  uint64_t total = 0;
  for (; node; node = node->link) total += node->u.value;
  return total;
}
```

### AArch64

```asm arm64.S
#ifdef __APPLE__
#define NAME(sym) _##sym
#else
#define NAME(sym) sym
#endif
.text
.p2align 2
.globl NAME(install)
NAME(install):
#ifdef MIXED
    mov x8, x3
#endif
    mov x3, #0
    mov x4, #0
    cbz x2, Lpublish
Lrun:
    sub x9, x2, x4
    mov x10, #2730
    cmp x9, x10
    csel x9, x9, x10, lo
    add x6, x4, x9
    mov x7, #24
    mul x9, x9, x7
    ldp x5, x10, [x0]
    add x11, x5, x9
    cmp x11, x10
    b.hi Lmiss
    str x11, [x0]
    mov x7, #1
    sub x10, x6, x4
    tbz x10, #0, Lpair
    add x4, x4, #1
    stp x7, x4, [x5]
    str x3, [x5, #16]
    mov x3, x5
    add x5, x5, #24
    cmp x4, x6
    b.eq Lnext
Lpair:
    add x4, x4, #1
    stp x7, x4, [x5]
    stp x3, x7, [x5, #16]
    add x4, x4, #1
    stp x4, x5, [x5, #32]
    add x3, x5, #24
    add x5, x5, #48
    cmp x4, x6
    b.ne Lpair
Lnext:
    cmp x4, x2
    b.lo Lrun
Lpublish:
#ifdef MIXED
    mov x0, x1
    mov x1, x3
    mov x2, x8
    b NAME(publish)
#else
    str x3, [x1, #16]
    ldp x4, x5, [x0, #16]
    sub x4, x1, x4
    add x5, x5, x4, lsr #4
    ldrb w6, [x5]
    cmp w6, #1
    b.ne Ldone
    mov w6, #2
    strb w6, [x5]
    ldr x4, [x0, #32]
    str x1, [x4], #8
    str x4, [x0, #32]
Ldone:
    ret
#endif
Lmiss:
    stp x29, x30, [sp, #-64]!
    mov x29, sp
    stp x0, x1, [sp, #16]
    stp x2, x3, [sp, #32]
    stp x4, x8, [sp, #48]
    mov x0, x3
    mov x1, x9
    bl NAME(refill)
    ldp x4, x8, [sp, #48]
    ldp x2, x3, [sp, #32]
    ldp x0, x1, [sp, #16]
    ldp x29, x30, [sp], #64
    b Lrun
.globl NAME(sum)
NAME(sum):
    mov x1, #0
    cbz x0, Lreturn
Lsum:
    ldp x2, x0, [x0, #8]
    add x1, x1, x2
    cbnz x0, Lsum
Lreturn:
    mov x0, x1
    ret
#ifndef __APPLE__
.section .note.GNU-stack,"",%progbits
#endif
```

### System V AMD64

```asm x64.S
.text
.p2align 4
.globl install
install:
#ifdef MIXED
    mov %rcx, -8(%rsp)
#endif
    mov %rdx, %r8
    xor %r9d, %r9d
    xor %ecx, %ecx
    test %r8, %r8
    je .Lpublish
.Lrun:
    mov %r8, %rdx
    sub %rcx, %rdx
    mov $2730, %eax
    cmp %rax, %rdx
    cmova %rax, %rdx
    lea (%rdx,%rdx,2), %rax
    shl $3, %rax
    add %rcx, %rdx
    mov (%rdi), %r10
    lea (%r10,%rax), %r11
    cmp 8(%rdi), %r11
    ja .Lmiss
    mov %r11, (%rdi)
.Lfill:
    inc %rcx
    movq $1, (%r10)
    mov %rcx, 8(%r10)
    mov %r9, 16(%r10)
    mov %r10, %r9
    add $24, %r10
    cmp %rdx, %rcx
    jne .Lfill
    cmp %r8, %rcx
    jb .Lrun
.Lpublish:
#ifdef MIXED
    mov %rsi, %rdi
    mov %r9, %rsi
    mov -8(%rsp), %rdx
    jmp publish
#else
    mov %r9, 16(%rsi)
    mov %rsi, %rax
    sub 16(%rdi), %rax
    shr $4, %rax
    add 24(%rdi), %rax
    cmpb $1, (%rax)
    jne .Ldone
    movb $2, (%rax)
    mov 32(%rdi), %rax
    mov %rsi, (%rax)
    add $8, %rax
    mov %rax, 32(%rdi)
.Ldone:
    ret
#endif
.Lmiss:
#ifdef MIXED
    sub $16, %rsp
#endif
    push %rdi
    push %rsi
    push %r8
    push %r9
    push %rcx
    mov %r9, %rdi
    mov %rax, %rsi
    call refill
    pop %rcx
    pop %r9
    pop %r8
    pop %rsi
    pop %rdi
#ifdef MIXED
    add $16, %rsp
#endif
    jmp .Lrun
.p2align 4
.globl sum
sum:
    xor %eax, %eax
    test %rdi, %rdi
    je .Lend
.Lsum:
    add 8(%rdi), %rax
    mov 16(%rdi), %rdi
    test %rdi, %rdi
    jne .Lsum
.Lend:
    ret
.section .note.GNU-stack,"",@progbits
```
