# Linux command and library dependencies

## Which file owns a dependency?

Inspect the file produced by the compiler before inspecting the host
that consumes it. A loader in the host's program headers or a C library
on its link line does not tell us what a Dart object needs. Keep the
process running the compiler separate from the program it builds too.

The starting tree is
[`1d1636be`](https://github.com/medz/dartc/commit/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197).
All measurements below identify their own compiler builds. The
[entry design](../ARCHITECTURE.md#linux-programs-without-imports) and
[parallel execution](../ARCHITECTURE.md#native-parallelism) explain the
contracts. These are the tests that can disprove them.

### Inputs and execution

The [Linux probes](https://github.com/medz/dartc/blob/cfc898cb79bf19780c71164f50c421162039d820/.github/workflows/linux-standalone.yml) at
[`cfc898cb`](https://github.com/medz/dartc/commit/cfc898cb79bf19780c71164f50c421162039d820) ran on a Neoverse N2 and an AMD EPYC
9V74. Both ran Linux 7.0.0-1020-azure, Dart 3.14.0 and Clang 18.1.3.
The [recordings](https://github.com/medz/dartc/actions/runs/50675081646) contain the native compiler identity,
kernel and CPU details, commands, complete ELF reports, programs, host
sources by revision, stdout, stderr and syscall traces. Both machines
ran 135 native tests, six repository checks and two Linux package tests.
Run the repository checks with the pinned language submodule present.

To reproduce one command with a native v0.6.2 seed from the release,
set `seed` to the absolute path of the verified executable. The workflow
pins the SHA-256 of each archive. Start in the selected checkout.

```sh
git submodule update --init third_party/language
dart pub get
dart run patchwork apply analyzer
mkdir -p build/linux-proof/empty
"$seed" tool/build.dart -o build/dartc-build
build/dartc-build --checkout="$PWD" --with="$seed"
dart test --tags native
dart test pub/dartc_linux/test

work=build/linux-proof
build/dartc test/parallel/shutdown.dart --report-backend --parallel=auto -o "$work/default"
build/dartc test/parallel/shutdown.dart --only-ssa --report-backend --parallel=auto -o "$work/empty/app"
cmp "$work/default" "$work/empty/app"
readelf -Wldhs "$work/empty/app"
sudo chroot --userspec="$(id -u):$(id -g)" "$work/empty" /app 24000000 24000001 7
```

The command omits `--target`. Check the reported native target, the
ELF machine and `backend=ssa` on both invocations. Each row ran in
a root containing only the executable. Both modes gave identical bytes
for each input on its host. Commas separate output lines. Each exit was
zero. The ELF files have no interpreter, dynamic dependency or unresolved
service. The byte counts include the headers.

| Input at this revision | Arguments | ARM64 B | x64 B | Output |
| --- | --- | ---: | ---: | --- |
| `bench/programs/record_sum.dart` | 37 | 2,016 | 1,904 | 1504830629 |
| `test/parallel/loops.dart` | 24000000 24000001 | 5,976 | 5,768 | 1954913424 |
| `test/parallel/shutdown.dart` | 24000000 24000001 7 | 8,952 | 8,952 | 1954913424, 7 |
| `test/collection/anchors.dart` | | 5,816 | 5,496 | 202 |
| `test/collection/handles.dart` with `Pointer<Void>` | | 2,080 | 1,952 | 1, 2 |
| `test/collection/relocated.dart` | | 1,936 | 1,856 | 105 |

For the loop answer, iterate `h = (31*h+i) mod 2^31` for
`0 <= i < n`. The two runs with seeds 37 and 53 give 86,727,461 and
1,868,185,963. The second output of `shutdown` comes from its third
argument. The finalizer probe writes A in main and B on return. The
second routine returns 42, but the process must still exit with 23.
Omitting the hook produces only A. A command without a hook pays for
neither a saved status nor a call.

### Inspect the mapping as well as the ELF file

The [child observer](https://github.com/medz/dartc/blob/cfc898cb79bf19780c71164f50c421162039d820/.github/standalone-witness/maps.c) records the executable
mappings at entry and at later system calls. Inspect
`maps/strict.constants.maps` and `maps/strict.shutdown.maps`. The only
file-backed user mapping is the program. Read-only pointer slots must
first be writable for relocation and become read-only before user code.
Their addresses are image base plus link-time offsets. The loop uses a
count and advances one 16-byte pair at a time. It never modifies text.
A failed protection change cannot expose mutable constants to the caller.
The independently tested stack and data segments have no execute bit.

The [library commands](https://github.com/medz/dartc/blob/cfc898cb79bf19780c71164f50c421162039d820/.github/workflows/linux-standalone.yml) cover `steps`, `pairs`,
`bindings`, `roots` and `abi/exports` with a generated C header in both
modes. The three products give 30 separate compile and call combinations
per host. See `results/libraries/{default,strict}/{object,static,shared}`.
Inspect the undefined symbols in each object, archive member and shared
image. The shared image still needs dynamic exports and relocation
tables. Its dependency list is empty. The C caller has its own link
line and dependencies. The `roots` object and archive also link with an
[independent freestanding C host](https://github.com/medz/dartc/blob/cfc898cb79bf19780c71164f50c421162039d820/.github/standalone-witness/bare_host.c) and
run without a user library or loader. The probes include repeated
`dlopen`, entry through real exports and `dlclose` by a hosted caller.

### Kernel services and negative cases

* The [guard-page checks](https://github.com/medz/dartc/blob/cfc898cb79bf19780c71164f50c421162039d820/.github/standalone-witness/abi_linux.c) exercise
  153,900 intervals on each architecture, including zero length, misaligned
  starts, overlap by one byte, a boundary next to an inaccessible page
  and the return address of the destination buffer. Each copy reads a
  whole group before the first store. Copy backwards exactly when
  `0 < dst - src < n` for the unsigned address difference. Earlier stores
  cannot then touch any unprocessed source byte. Both x64 return paths
  leave the direction flag clear. The lock probe checks 200,000 updates.
* The [pipe caller](https://github.com/medz/dartc/blob/cfc898cb79bf19780c71164f50c421162039d820/.github/standalone-witness/pipe.c) forces short writes.
  Advance by the byte count reported by the kernel, including when that
  crosses an iovec boundary. A negative `EINTR` changes no offset.
  On `EAGAIN`, poll for writable output and retry after interruption.
  The transcripts in `io/` include an interrupted poll, nonblocking
  writes, a closed reader and a full device. A broken pipe ends the
  command cleanly. A full device gives exit 1 and `errno = 28` on stderr.
* A worker starts with blockable signals masked. The owner restores its
  mask after the attempt, including a failed clone. Across six C hosts,
  [signal delivery](https://github.com/medz/dartc/blob/cfc898cb79bf19780c71164f50c421162039d820/.github/standalone-witness/signal_owner.c) reached the owner 1,394 times
  on ARM64 and 1,203 times on x64, with zero misdeliveries. The worker
  cannot call into host TLS. The kernel's clear-TID wake uses a shared
  futex. The parent waits for the zero word before unmapping the stack.
  A failed clone, stack mapping, stack protection or mask change before
  launch leaves the work with the owner. See the separate failure and
  recovery traces in `maps/`.
* The pool lock orders enrollment and removal of each private waiter.
  The notifier saves the successor before marking the node and never
  uses a node after unlocking. A waiter links its frame before releasing
  the lock, retests after reacquiring it and can return only after removal.
  A notification before the sleep changes the expected futex word, so
  the kernel cannot put that thread to sleep on the old value. Each
  enrollment uses a fresh frame lifetime. A wrapped sequence number
  cannot make an old wait indistinguishable from a new one.

The [caller entry test](https://github.com/medz/dartc/blob/ae5c8d82103c18e6613ef35c64d704f93b33c7ec/.github/workflows/linux-standalone.yml) follows a read-only pointer to
a writable descriptor and a second pointer at byte 120 in the zero-filled
tail. Omitting the caller's relocation step produced `SIGSEGV` on ARM64
before either call. The [native rerun](https://github.com/medz/dartc/actions/runs/50679931134) requires `AB`, two arguments and status
3, the initial `argc` including the executable. Changing the raw branch
to a call with a return address on the stack would break that contract
on x64. The callback belongs to the caller. Running it in the wrapper
too would produce an extra byte.

### Worker lifetime and stack limits

[Observe a Linux child](../test/parallel/linux.c) at clone, exit and
stack release. Read each TID's scheduled CPU time and check that the
kernel has cleared the TID before releasing the stack. The wall interval
starts **before** clone and ends after release. The owner's CPU interval
starts later, at the clone event. If the sum exceeds the enclosing wall
interval, at least some execution must overlap. The observer can supply
a sparse affinity mask and load samples to test policy decisions. Its
timings serve as overlap witnesses only.

For the [mixed caller logs](https://github.com/medz/dartc/actions/runs/50675081646), see
`results/mixed/*.joins`. With an eight-CPU policy sample,
`test/parallel/mixed.dart` produced 3360142687732073475 on both hosts.

| Host | Owner CPU ns | Worker CPU ns | Wall ns | Minimum overlap ns |
| --- | ---: | ---: | ---: | ---: |
| Linux ARM64 | 21,505,592 | 21,309,544 | 21,885,258 | 20,929,878 |
| Linux x64 | 20,014,358 | 19,770,240 | 20,430,398 | 19,354,200 |

`transfer.dart` joined three workers for disjoint bytes. Its overlapping
case joined none. Both printed 4. An externally owned destination or
source in `outside.dart` kept the work serial and printed 130. These are
mixed commands. In particular, the strict compiler declines
`mixed.dart:10:11` at the radix conversion. Count the selected SSA
functions separately from the surrounding command. The
[parallel tests](../test/parallel_test.dart) also check the native
boundary between scalar calls, minimum and maximum budgets, startup
failures and idle pool shutdown.

A mixed entry can use the caller's stack. In `results/stack/`,
`test/crossing/stack.dart` caught the overflow and printed the number of
entries before unwinding. Raising the soft limit from 512 to 1,536 KiB
changed the observed depth from 12,035 to 44,743 on ARM64 and from
11,864 to 44,759 on x64. The checks require a positive depth and an
increase, leaving room for the initial stack contents. The same
ordering held after denying the mapping query, interrupting the first
read, and making the [reader](https://github.com/medz/dartc/blob/cfc898cb79bf19780c71164f50c421162039d820/.github/standalone-witness/map_reads.c) return
one byte at a time (1,704 and 2,130 reads respectively). An unlimited
soft limit let all 100,000 invocations finish without that exception.
See the [stack contract](../ARCHITECTURE.md#main-stack-on-linux).

### Compiler ownership and a depth limit

The [source sweep](https://github.com/medz/dartc/blob/8b2e544b7213c8c64ab6426340bec28557120778/.github/standalone-witness/sweep.dart) uses 54 source files and
checks both the emitted image and the running process. See
[the two Linux logs](https://github.com/medz/dartc/actions/runs/50683059962) under `sweep/execution.jsonl`.
On **each** Linux host the ordinary build selected SSA for 45 files, a
mixed build for three and the previous compiler for six. The nine
programs in the latter two groups ran in a hosted environment. Strict
compilation rejected all nine. The 45 SSA programs produced 180 images
across the four builds. All 180 passed the structural checks.

| Mode | Inputs with the expected answer and mappings | Failed inputs |
| --- | ---: | ---: |
| Default | 70 | 0 |
| Strict | 70 | 0 |
| Strict with automatic parallelism and symbols | 70 | 0 |
| Strict with MIR simplification disabled and symbols | 62 | 8 |

The last row is a **failure**. To eliminate differences in the stack
limit and filesystem, the [next run](https://github.com/medz/dartc/actions/runs/50688723341) used an 8 MiB hard and soft
limit for both invocations. The [observer](https://github.com/medz/dartc/blob/b08673c71830614bb84cffaf96bce56e5a79c6fa/.github/standalone-witness/maps.c) retains
a read-only directory descriptor for procfs and drops privileges before
forking. The child closes that descriptor before starting `/app`. A fifth
build adds `--only-ssa --parallel=1,none --symbols`. On each Linux host
all 225 SSA images passed structural inspection, and the fixed schedule
passed 70 inputs. Only the same eight unsimplified runs failed, both in
the isolated executions and under observation. The workflow intentionally
reports failure for these results.

See `results/depth/observed.tsv` in the earlier run for the separate
comparison with explicit limits. Both `1d1636be` and `8b2e544b` failed on the same inputs on
macOS ARM64, Linux ARM64 and Linux x64. With an 8 MiB stack the
unoptimized recursive calls in `test/parallel/{pair,batches,private,serial}.dart`
hit unmapped memory on two, one, four and one inputs respectively.
With optimization enabled all eight inputs passed. The Linux fault
records put the access just below the accessible stack on both CPUs.

Reproduce a smaller case with
[this recursive function](https://github.com/medz/dartc/blob/8b2e544b7213c8c64ab6426340bec28557120778/.github/standalone-witness/depth.dart).

```sh
build/dartc depth.dart --report-backend --only-ssa --no-simplify-mir --symbols -o build/depth
(ulimit -s 512 && build/depth 100)
(ulimit -s 512 && build/depth 32768)
(ulimit -s 2048 && build/depth 32768)
```

The first call prints 338350. The second dies with `SIGSEGV` and the
last prints 11728660905984. The sum is `n(n+1)(2n+1)/6`.
The stack check used at a mixed boundary does not establish safe
unwinding in an independent SSA command.

The [caller label tests](https://github.com/medz/dartc/actions/runs/50683936784) cover caller-owned
text and data symbols with the same names as private entry and
relocation labels. Reusing a private name could previously replace a
pointer or branch target. Reserving fresh labels keeps the caller's
addresses intact even when it defines several such symbols together.

### Process handles and storage ownership

`DynamicLibrary.process` and `lookupFunction` are specified in
[dynamic_library.dart](../src/sdk/std/lib/ffi/dynamic_library.dart).
After `close` the object can no longer be used for lookups. Dartc
reports `StateError` for a lookup through that closed object or an
alias. An independent open handle must still work. In
[handles.dart](../test/collection/handles.dart) the successful path
writes byte 31, reads 1 through a typed pointer and releases the memory
before printing 2. A lookup that fails to check the alias would print
0. Signature recognition requires the actual C ABI for the service.
For instance, a lookup named `malloc` with the wrong size parameter
does not authorize a direct allocation.

The [earlier build](https://github.com/medz/dartc/actions/runs/50676739194) supported only `Pointer<Void>`
for local allocation. The [typed caller](https://github.com/medz/dartc/actions/runs/50678022305) also works with
a byte pointer. Its 32 and 48 byte allocations have overlapping
lifetimes. Mapping and unmapping on every call cost about 315 ms on
ARM64 and 144 ms on x64 for 32,771 pairs. A private command that needs
both operations now reserves 4,112 zero-filled bytes. The fast
path belongs to the owner. Workers have no pointer to this storage.
Hosted exports and a process that can exchange pointers with a named
library must not mix allocators.

* Let `w` be the occupancy word. Unless it is full, `w | (w+1)`
  changes just its first zero bit. Adding one clears only the trailing
  ones and sets that zero. This also works for 63 trailing ones.
  The trailing zero count of the complement gives its index `i`.
  The address is `alignDown(wordAddress + 16, 16) + 64*i`. Word
  alignment gives a gap of 8 or 16 bytes. No slot overlaps the mask
  and even slot 63 ends within the reservation. Releasing a live
  pointer toggles just its own bit. A null pointer has no effect.
* A full mask or a request above 64 bytes takes the mapping path.
  Reject addition overflow and signed lengths below the 16-byte
  header. On success save the total extent in the header. Unsigned
  address subtraction distinguishes a pointer inside the payload
  from any mapping outside it, even below the payload address. A
  zero-sized allocation remains releasable.
* The [bounds probe](https://github.com/medz/dartc/blob/0b02a1baeaa19f7d7a908bc1e74284c15afc9155/.github/standalone-witness/pair/bounds.c) tests both
  placements of the word. It writes all bytes, checks disjointness
  and alignment, releases slots in a permutation, tests every size
  from zero through 64 at each position and keeps multiple mappings
  live. The [traces](https://github.com/medz/dartc/actions/runs/50681311945) include
  `pair/strict-limit.live` for 66 concurrent allocations. The mask
  goes from empty to full and back to empty. The checksum is
  `66*67 = 4422`. Three 4,097-byte requests give 12. For two sizes
  above one page, injecting failure in either position left five
  successful releases in three iterations.
* In `pair/strict-exit.live` the mask reads 0 at entry, 1 at both
  writes and 0 at process exit. A finalizer that never ran would
  leave the bit set. See the
  [public finalizer contract](../src/sdk/std/lib/ffi/native_finalizer.dart)
  for the distinction between a live resource and a detached one.

The [two-alignment run](https://github.com/medz/dartc/actions/runs/50709866212)
also checks the reverse calculation from a live pointer. Subtract
the address of the word. Dropping six low bits gives exactly `i`,
since the gap of 8 or 16 is smaller than 64. A separate mapping
cannot start inside the reservation. For an address below the word,
unsigned wrap leaves an index above 63. The test assumes a live allocation. An arbitrary
integer lies outside the release contract. The measured change in release time alone was inconclusive on
both hosts for 11,992,309 pairs.

### Finding a free bit on x64

Count the low zeroes of the complement only on the edge where the
complement is nonzero. The emitter needs the very same value at
the branch and at the scan. A second incoming edge, testing another
value or entering on the zero edge invalidates the inference. This
matters on x64 because [BSF](https://www.felixcloutier.com/x86/bsf)
and [BSR](https://www.felixcloutier.com/x86/bsr) leave the destination
undefined for zero. The general path keeps the zero replacement.
For a high-bit scan, xor with 63 maps the index to the high zero count
and the replacement 127 to 64. A nonzero low-bit scan can use the
[TZCNT encoding](https://www.felixcloutier.com/x86/tzcnt). Older
processors execute BSF with the same result, and the code consumes
no flags from the scan.

The slot address also needs a scale of 64. For any power of two
that fits the positive signed immediate here, subtracting a product
with the negative scale is adding a shift of the index modulo
2⁶⁴. Keep the base intact. The emitting instruction may overwrite
the index only in a scratch register or when allocation proves that
the live interval ends before the result. A loop back edge can keep
the index alive. The
[independent caller](https://github.com/medz/dartc/blob/2733308c198f8ea28082d8779f07f945f14b9582/.github/standalone-witness/scan/scan.c)
checks both scan directions, wrapping sums, shifts by 3, 4, 6, 30
and 31, a shared base, a further read and loop reuse. See the two
7,800-check reports and disassemblies in `scan/`.

The [first scan change](https://github.com/medz/dartc/actions/runs/50705726360)
alone made the long pair loop about 2.7% slower. In the
[next run](https://github.com/medz/dartc/actions/runs/50713650777),
the combined selection reduced hot time from 5.69 to 4.74 ns per
allocation and release over 13,004,311 pairs. Optimized C took
4.98 ns. Whole-program times in the same units were 5.71, 4.75
and 5.00. Both program files were 2,536 bytes with 1,600 bytes of
text. Compare `before-pair-13004311` and `pair-13004311` in
`allocations.jsonl`. These times do not establish a gain for large
allocations. All four comparisons with C for the two mapping
workloads were inconclusive.

### When can the process own an allocation?

Start with [this caller](https://github.com/medz/dartc/blob/98d68f9cda86957ba395b084ffe66ad3f71933dc/.github/standalone-witness/choice.dart).
Its main function allocates one byte, stores 42, reads the byte
through a typed pointer and frees it. A separate function opens
`./optional.so`. Compare removing the call, guarding it with
`false`, guarding it with `2 * 3 == 5` and inspecting the command
arguments. The first three leave no call to a provider in the selected
functions. The fourth can open the library. Keeping all discovered
functions for the decision could import the loader even after the path
string disappeared.

The first comparison used a native ARM64 Linux guest on an Apple
M3 Max. The x64 column in that comparison measures only the file.
The independent
[native probe](https://github.com/medz/dartc/blob/98d68f9cda86957ba395b084ffe66ad3f71933dc/.github/workflows/linux-standalone.yml) ran both architectures.
The [recordings](https://github.com/medz/dartc/actions/runs/50698579528) under `results/` confirm the
new sizes on both native hosts, with 152 native tests passing on each.

| Compiler | ARM64 default or strict | ARM64 strict plain | x64 default or strict | x64 strict plain |
| --- | ---: | ---: | ---: | ---: |
| [`b5e6c2d7`](https://github.com/medz/dartc/commit/b5e6c2d76e48c87bb7ad156bf7b7ad4fc690ce0e) | 3,392 | 3,792 | 3,264 | 3,584 |
| [`98d68f9c`](https://github.com/medz/dartc/commit/98d68f9cda86957ba395b084ffe66ad3f71933dc) | 2,184 | 2,568 | 2,056 | 2,376 |

Plain adds `--no-simplify-mir` to `--only-ssa`. All commands also
pass `--report-backend`. For each mode the two dead calls now produce
the same bytes as removing the call. In `reached/` the empty-root
probe checks the executable mappings and the output 42. Supplying a
live argument must still yield three lines, open, close and 42.

In the [exchange caller](https://github.com/medz/dartc/blob/98d68f9cda86957ba395b084ffe66ad3f71933dc/.github/standalone-witness/exchange.dart),
a process allocation happens *before* the decision to load a library.
[The provider](https://github.com/medz/dartc/blob/98d68f9cda86957ba395b084ffe66ad3f71933dc/.github/standalone-witness/exchange.c) reads the
last of 32 bytes, allocates its reply, writes the incremented value
and releases its input. Dart closes the library, reads 42 and releases
the reply. Both releases must use the same allocator as the original
allocation. Without an argument the caller releases its own allocation
and prints 7. With an argument and no provider it must fail at the
open, with `ArgumentError` and no stdout.

### A finalizer found through an alias

In [tokens.dart](../test/collection/tokens.dart) the allocation uses
a process handle and the finalizer uses an alias of that handle.
The address type must be compatible with
[`NativeFinalizerFunction`](../src/sdk/std/lib/ffi/native_finalizer.dart).
The native callback receives one pointer and returns void. The
[handle contract](../src/sdk/std/lib/ffi/dynamic_library.dart) still
requires the close check before looking up the address. On normal
shutdown a live registration must run even if no collection took place.

The [native traces](https://github.com/medz/dartc/actions/runs/50712773559)
cover both Linux hosts. Read `tokens/token-strict.slots` with the
output `42` and the empty-root mappings in `token-strict.root-maps`.
The occupied mask was zero at entry, one at the write and zero on
exit. With symbols, both default and strict files were 6,512 bytes
on ARM64 and 6,528 on x64. With MIR simplification off they were
7,056 and 7,040 bytes respectively.

Repeat with the [explicit provider](https://github.com/medz/dartc/blob/dffacf34b9ea103ff0e6008a515639a83af0069c/.github/standalone-witness/tokens.c).
The order was `taken`, `42`, `freed`, `closed` in all three modes.
A missing provider failed at open with `ArgumentError`. A missing
name on an open handle also produced `ArgumentError`. After close
that same lookup produced `StateError` before checking the name.
The named provider still needs dynamic loading.


### Explicit dynamic lookup is still a dependency

An unqualified `process()` lookup can refer to a symbol supplied by
the user's loader. The [weak symbol probe](https://github.com/medz/dartc/blob/cfc898cb79bf19780c71164f50c421162039d820/.github/standalone-witness/optional.S)
records a bit for each of `sample`, `dlsym`, `dlopen`, `dlclose`,
`__libc_start_main` and a loader-provided finalizer, in that order.
The [results](https://github.com/medz/dartc/actions/runs/50675081646) in `optional-start.log` match on both CPUs.

| ELF startup | No preload | Library without libc | Library using libc |
| --- | ---: | ---: | ---: |
| No interpreter or dependency | 0 | 0 | 0 |
| Interpreter alone | 32 | 33 | 63 |
| Interpreter and libc | 62 | 63 | 63 |

For example, `test/parallel/foreign.dart` calls a preloaded
`dartc_test_mark`. Dropping the interpreter silently loses that
user symbol. Leaving the interpreter alone sees the symbol but does
not supply a public loader API. The
[Dart lookup](https://github.com/medz/dartc/blob/cfc898cb79bf19780c71164f50c421162039d820/.github/standalone-witness/process.dart) prints 1, 2, 5
without a preload and 42, 2, 5 with the independent library.
This covers absence, presence and a lookup after close.
The middle 2 exposes `cos` from an implicit math dependency at
this revision. The callback run below retests it after #415.
An application
does not request a math library merely by looking up a name.

The code asset probe in the [startup and asset run](https://github.com/medz/dartc/actions/runs/50668335553)
uses `test/assets/program.dart` and `test/assets/code_asset.dart`.
Under `assets/provider`, both builds of the provider report SSA. The
bundled, system and process callers print 5 and true, exit 0 when
present, and exit 255 when the provider is missing. See the
`absent/err` files for the exception and the `trace` files for the
paths. The lookup caller prints true twice. At this revision the
ordinary compiler reports `legacy` on the callers. The strict compiler
refuses them at `program.dart:12:22` or `code_asset.dart:4:3`. An SSA
provider alone cannot establish native support for these callers.

### Closed callbacks and C hosts

The [callback run](https://github.com/medz/dartc/actions/runs/50696438986) uses
[the compiler and probes at `6100823f`](https://github.com/medz/dartc/blob/6100823f973a8e6c864aa3f9cdb8192638868c47/.github/workflows/linux-standalone.yml)
after [#415](https://github.com/medz/dartc/pull/415).
Each Linux host passed 54 callback, library and parallel tests.
The command and the C host have different obligations.

* [The owner](../test/callbacks/owner.dart) and
  [the inbox](../test/callbacks/inbox.dart) materialize the native
  entries in a command that opens no library. Under
  `callbacks/isolated/`, default, strict and strict without MIR
  simplification run as uid 65534 with just the program in the root.
  Both closing twice and clearing `keepIsolateAlive` finish normally.
  With a live registration, the observer waits for a real sleep after
  the answer, then sends SIGTERM. It records `gettid` and `ppoll` for
  the owner and a futex wait for the inbox. These commands exercise
  startup, waiting and closure. The programs below exercise delivery.
* [The C host](../test/callbacks/host.c) invokes the local entry and
  posts from a different thread to the listener. The wrong-thread
  control catches SIGABRT and exits with 73. The Linux listener uses
  the same private queue at both ends. The owner links its one-use
  wait record under the mutex. The producer unlinks it, sets the word
  and wakes one waiter before releasing the mutex. A wake before the
  kernel wait makes the comparison fail. A wake without publication
  cannot pass the owner's check after it reacquires the mutex.
* [The re-entry caller](../test/library/reentry.c) has two C threads.
  A nested call can acquire recursively only while the calling thread
  owns the lock. Its outer frame keeps the owner alive. The outermost
  release clears the owner before unlocking. An exit handler calls back
  with an outer frame still suspended. See `callbacks/reentry/` for
  the two output lines, 33 and 4950, across all three library kinds and
  three modes. The files supplied to C have no undefined service.
  The caller itself uses pthreads.

On ARM64 a listener needs the ticket operation. The
[observer](https://github.com/medz/dartc/blob/6100823f973a8e6c864aa3f9cdb8192638868c47/.github/standalone-witness/maps.c)
reads `AT_HWCAP` on the initial stack at process entry. In the strict
run it saw `0xeeffffff` there and in the program's capability word.
For the counterexample it withheld just HWCAP_ATOMICS, producing
`0xeefffeff` at both points. The listings select LDADDAL and the
LDAXR loop respectively. This checks the branch condition and both
instruction sequences. It does not count retired instructions.

### Which thread receives the abort?

A rejected [local callback](../test/callbacks/local.dart) must not
continue with a fabricated result. The
[ABI probe](https://github.com/medz/dartc/blob/67edc7a0d47cfffb3aea9390b01399a033029849/.github/standalone-witness/abort-mask.c)
waits for the child and distinguishes a fatal signal from a numerical
exit status. Follow [abort(3)](https://man7.org/linux/man-pages/man3/abort.3.html).
Unblock SIGABRT on the failing thread. Ask the kernel to deliver it
to that thread. If the handler returns or the signal was ignored,
restore the default disposition and deliver it again. This path does
not run application exit handlers or return to the rejected call.

* With a blocked signal at entry, the earlier code exited with status
  134 in the Linux ARM64 guest. The installed C handler never ran.
* In the [native run](https://github.com/medz/dartc/actions/runs/50706284732),
  see `abort/outcomes` on each Linux host. In all three compiler modes,
  both initial masks gave exit 73 for the handler that exits. Ignoring
  the signal or returning from the handler ended the child with signal
  6 in the other twelve runs per host.
* A handler that always exits 73 could run on the wrong thread. The
  [C host](../test/callbacks/host.c) now marks the invoking thread in
  its own lock-free atomic storage. In the same guest, deliberately
  raising SIGABRT on the owner changed the observed exit from 73 to 76
  in all three modes. Only the foreign thread still gave 73.

### Which external names still require a provider?

At `6100823f`, `callbacks/imports/provider.log` records both a process
lookup and an explicit open of `libc.so.6`. Both returned 79241 for
`labs(-79241)` and reported `hypot` absent on both hosts. This resolves
the extra libm seen in the earlier process probe. The ELF reports still
show the interpreter, libc and references to `__libc_start_main`,
`dlopen`, `dlsym`, `dlclose` and `exit`. Count the process case as a
remaining compiler dependency.

At `98d68f9c` the same `cos` probe as above prints 1, 4, 5 without
a preload and 42, 4, 5 with either provider. Neither the process
lookup nor the named lookup added libm to the maps. See
`maps/strict.{none,bare,with-libc}.process` and the matching `.maps`
files in the [reachability run](https://github.com/medz/dartc/actions/runs/50698579528).

Direct unresolved references in a caller-supplied object are different.
The caller reads the address of `signgam` and checks it against the
provider's address. The explicit functions return 9 for `sqrt(81)`, 2
for `ceil(1.25)`, 5 for `hypot(3,4)` and 7 for `fmaximum(-12,7)`.
See `data.elf`, `direct.elf`, `modern.elf` and the actual loader trace
under `callbacks/imports/`. Removing these imports on the strength of
the lookup examples would break a real caller.

## What the compiler itself still imports

This is a different executable. The
[native compiler runs](https://github.com/medz/dartc/actions/runs/50666250600) report `backend=mixed`
on Linux. Strict self-compilation fails at the generated entry
`main.dart:12:14`. The native compiler still needs the system
interpreter, libc and libm even when the command it produces has no
imports. On macOS the system library is libSystem.

To identify each use, build the same compiler again with `--symbols`.
Check that its text bytes and undefined symbols match the distribution.
Use the [decoder](https://github.com/medz/dartc/blob/81031d0e698d17021495c2b59d6e7622c79cacc0/.github/standalone-witness/call_sites.dart) to associate each
import slot with its stub, each branch or address reference with its
stub and each instruction with the function containing it. Inspect
`callers/{calls,owners}.tsv`. Counts agree on the two Linux CPUs.

| Image | Imported symbols | Branches | Address references | Uses in `dart.*` |
| --- | ---: | ---: | ---: | ---: |
| CLI | 58 | 48 | 53 | 96 |
| Compiler shared library | 62 | 52 | 54 | 96 |

The second row was checked on release images generated on macOS ARM64
at `cfc898cb`. Both architectures were inspected. Only the ARM64
images of that release set also ran in the local Linux VM.
The `dart.*` prefix identifies calls from the older generated bodies.
For the other references, `.write` calls `write` and
`__errno_location` in both images. In the CLI, `.start` calls
`signal` and `exit`. The hosted `.linuxEntry` transfers control to
`__libc_start_main`. In the library, `.enter` uses a pthread mutex,
thread identity and the pthread stack attributes. `.leave` calls
unlock and abort. `.export.0` can also call abort. Removing those
imports requires replacing the remaining callers and their actual
contracts. The `pub/` changes here leave those callers in place.

### Published command and API consumers

The [package caller](https://github.com/medz/dartc/blob/59b2b35b54807cb45c83cd5f4278294b758c6313/.github/standalone-witness/ship.dart)
uses `test/collection/relocated.dart` for command entry and
`test/library/steps.dart` for all three library forms. With options
omitted the API on all three hosts produced macOS ARM64 files. The
program was 33,115 bytes, the object 5,360, the archive 5,664 and
the shared library 49,912. Only native outputs enter the execution
check. The following table uses
`CompileOptions(target: hostTarget!, namesFunctions: true)` and the
matching CLI `--symbols` option, without an explicit CLI target.

| Execution host | Program bytes | Object | Archive | Shared |
| --- | ---: | ---: | ---: | ---: |
| macOS ARM64 | 33,227 | 5,360 | 5,664 | 50,424 |
| Linux ARM64 guest | 2,384 | 6,888 | 7,116 | 6,552 |
| Linux x64 | 2,304 | 4,776 | 5,004 | 6,536 |

The two ARM64 checks used the release set built on an Apple M3 Max
at [`171c4b28`](https://github.com/medz/dartc/commit/171c4b283f3316887bc00a21d884e8e39c737bbc).
Linux ARM64 ran in Docker on the same CPU. The
[x64 release run](https://github.com/medz/dartc/actions/runs/50719558579)
at [`59b2b35b`](https://github.com/medz/dartc/commit/59b2b35b54807cb45c83cd5f4278294b758c6313)
added the package probe and its commands. Compiler sources were
unchanged between these revisions. Inspect `shipped/api.log`,
`shipped/native/`, `shipped/omitted/` and `shipped/sites/` in that
run. The x64 library has 62 imports and 106 references, 96 of them
in older bodies. Its libc and libm imports are visible in
`shipped/sites/headers`.

Default and strict CLI builds both reported SSA and matched the API
bytes, including the C headers. The two command invocations printed
105 and 72. Both Linux programs also ran as uid 65534 with only
the program in the root. Each of the nine independent library callers
returned `5 1 -2147483648 1333333000 10201`. A successful release
consumer check does not establish that the compiler can build itself
with the strict backend.

## Concurrent calls from C

[The seven exports](../test/library/steps.dart) include two calls that
allocate a list and five small integer functions. One of the integer
functions also calls another export from Dart. An invocation that never
returns can prevent a later invocation from returning. Removing the
entry lock altogether changes that behavior.

A bounded call tree using total integer operations on its arguments
can compute its result without consulting shared state. Its observable
effect is returning that one word. The C entry can take its place in
the call order at an aligned acquire load of the lock after the ABI
conversion. If free, the load orders the result before the next holder.
If busy, enter and leave the same queue as every exclusive caller.
Suspended or nonreturning holders still prevent publication. The ordinary
lock uses states zero for free, one for held and two for a holder with
a wake obligation. A failed try leaves the obligation intact. Acquiring
on the contended path as two propagates a wake to the next sleeper.

An internal call must not wait on its own C entry. A read of a foreign
pointer, a binding, a change to the floating-point environment or a heap
effect cannot cross the ordering point. The return proof rejects back
edges. Recursive calls require a strict progression through the three
possible orderings of a pair of words. A conservative 4 KiB bound
applies to the integer computation.

[The C observer](../test/library/order.c) holds a real allocating call
at its first mapping request. A peer calls one export. The observer
requires a private futex wait by that peer and a wake at the same address
by the first caller. Both must return the expected values, 5151 and 5.
An unlocked negative control must be detected before the owner resumes.
See `contended/` in the [native observations](https://github.com/medz/dartc/actions/runs/50685881993).
Each Linux host passed 45 contended calls and nine negative controls
across object, archive and shared library, ordinary, strict and strict
without MIR simplification.

[The binding caller](../test/library/bindings.c) starts four threads at
a barrier. After two known deposits each makes 4,096 deposits of one.
Each thread's observed balances must increase, their union must be the
integers 16 through 16,399 without duplicates and the final read must
agree. A correct final balance alone would miss a race between an
update and a subsequent read of its result.

### Accounting for synchronization

The [earlier run](https://github.com/medz/dartc/actions/runs/50684544441) at `d0eb9d8e` and
[first revision](https://github.com/medz/dartc/actions/runs/50685881993) at `12c0ad84` used the same
pthread controls. Five exports times three library kinds and two timing
intervals gave 30 comparisons per Linux host. All 30 were slower than
the C control before the change and faster in the next run. These
were different runners. The following costs describe the two runs
separately. Each hot loop calls `direct_sum` 4,000,003 times.

| Host | Earlier ns/call | C in that run | Next ns/call | C in that run |
| --- | ---: | ---: | ---: | ---: |
| Linux ARM64 | 15.109 | 6.53 | 0.894 | 6.51 |
| Linux x64 | 14.118 | 3.99 | 0.529 | 3.65 |

The `entries/` directories contain the fresh binaries, listings and
host answers from both revisions. The optimized files changed as follows
in bytes. Count the library separately from the linked host.

| Host | Object | Archive | Shared |
| --- | ---: | ---: | ---: |
| Linux ARM64 | 7840 → 7280 | 8068 → 7508 | 5112 → 4856 |
| Linux x64 | 5728 → 5352 | 5956 → 5580 | 4952 → 4824 |

The [second control set](https://github.com/medz/dartc/tree/2f811b5b01b26cfeabe0f614144f133e699f4b3e/.github/standalone-witness/order) uses
independent C11 atomic and hand-written assembly implementations of the
same ordering protocol. It retains the C and assembly list algorithms
and the original caller. Its [measurements](https://github.com/medz/dartc/actions/runs/50686268706) include a
comparison of both compilers on one runner. The stronger controls are
necessary to distinguish the cost of changing the protocol from the
cost of generating code for it.

### Local calls in objects and archives

A private call can be bound when both the caller and destination are
fixed offsets in this input text section. If its final base is B, then
(B + S) + A − (B + P) = S + A − P. The displacement uses the branch
instruction address on [AArch64](https://github.com/ARM-software/abi-aa/blob/main/aaelf64/aaelf64.rst).
On [x64](https://docs.oracle.com/cd/E19253-01/817-1984/chapter6-54839/index.html),
the addend accounts for the bytes from the relocation to the end of the
instruction, including a possible immediate after the displacement.
A reference from text to data is a counterexample. Changing their
relative placement changes the displacement. Page addresses, out-of-range
branches and imported targets also retain their linker relocations.

The [placement check](https://github.com/medz/dartc/blob/004e75ffd412b636fd8a2dc7b717c2cb93b6aead/.github/workflows/linux-standalone.yml) compares `b16951ba` with `004e75ff`.
The latter includes the binding change from `ce666876`. Each row sums
the five strict outputs for roots, steps, pairs, bindings and exports.
The object relocation counts include all sections. Each omitted ELF64
RELA entry saves 24 bytes.

| Host | Relocations | Object bytes | Archive bytes | Shared bytes |
| --- | ---: | ---: | ---: | ---: |
| Linux ARM64 | 370 → 233 | 24112 → 20824 | 25104 → 21816 | 25224 → 25224 |
| Linux x64 | 198 → 54 | 19320 → 15864 | 20312 → 16856 | 24824 → 24824 |

Both [native jobs](https://github.com/medz/dartc/actions/runs/50693250208) ran all five callers with both compiler
modes and all three kinds. With identical input names and runtime
search paths, all 30 linked executables on each host are byte-identical
across revisions. Compare `reloc-parent` and `reloc-bound` under
`libraries/<mode>/<kind>` using the `-fixed` executables. The size
saving is in the link inputs.

### Arithmetic in an exported word

For a result observed by C in `n` bits, reduction modulo 2ⁿ
commutes with addition, subtraction, multiplication and bitwise AND.
In a single block containing just these operations and literals, the
upper bits of an integer input at least as wide as that result cannot
affect the result. A narrower signed input still needs extension.
Comparisons can observe the upper bits and so can a shift count.
The [entry tests](../pub/dartc_lowering/test/entries_test.dart)
exercise both limits. The ABI still controls stack loads and result
conversion.

A separate x64 case selects one of two values by the sign of a wrapped
sum. ADD sets the sign flag from bit 63. Using the signed less-than
condition on the same addition would also consult overflow. For
example the largest signed word plus one is negative after wrapping.
The [native comparison](https://github.com/medz/dartc/actions/runs/50697279505) covers the caller
and the [emitter test](../pub/dartc_x86_64/test/emitter_test.dart)
checks the instruction choice.

For five short exports, count one hot loop and one whole program
per object, archive and shared library. These 30 cases on each host
use the [atomic C control](https://github.com/medz/dartc/blob/cd9a5cb276cdeb27c9d71527ef102822416b5dda/.github/standalone-witness/order/seven.c) and the
[ARM64](https://github.com/medz/dartc/blob/cd9a5cb276cdeb27c9d71527ef102822416b5dda/.github/standalone-witness/order/entry.arm64.S) or
[x64](https://github.com/medz/dartc/blob/cd9a5cb276cdeb27c9d71527ef102822416b5dda/.github/standalone-witness/order/entry.x64.S) assembly implementation.
Run the extra caller and list cases separately. The table counts the
long loops in `seven.jsonl`. Where a run needed longer batches,
use the batch comparison and retain the initial results for inspection.

| Run | Host | Faster than C | Slower | Inconclusive |
| --- | --- | ---: | ---: | ---: |
| [Acquire load](https://github.com/medz/dartc/actions/runs/50690722820) | Linux ARM64 | 17 | 4 | 9 |
| [Acquire load](https://github.com/medz/dartc/actions/runs/50690722820) | Linux x64 | 0 | 14 | 16 |
| [Narrow result](https://github.com/medz/dartc/actions/runs/50698001131) | Linux ARM64 | 12 | 8 | 10 |
| [Narrow result](https://github.com/medz/dartc/actions/runs/50698001131) | Linux x64 | 0 | 0 | 30 |
| [ARM64 entry placement](https://github.com/medz/dartc/actions/runs/50702774079) | Linux ARM64 | 22 | 2 | 6 |

[Placement](../pub/dartc_object/lib/elf.dart) operates on independent
functions before assigning instruction addresses. An ARM64 function
spanning two fetch blocks can trade places with a longer body when
their lengths have the same remainder modulo 32. Every intervening
start changes by a whole number of blocks. No bytes are inserted.
The linker can choose a different alignment for the section. In the
last run, the shared `direct_sum` case was still slower by 1.73% hot
and 1.67% over the whole program. A [separate alignment trial](https://github.com/medz/dartc/actions/runs/50708377397)
did not establish a gain in any of the 30 comparisons with its
parent. It was removed.

### ARM64 multiplication and argument parsing

The low `k` bits of `x * y + z` agree with
[MADD](https://www.scs.stanford.edu/~zyedidia/arm64/madd.html) at
that width, even on overflow. All three register operands are read
before writing the result. The product must have a single consumer.
The 32-bit instruction also needs a single following mask that
discards every bit above bit 31. Reusing the product, subtracting in
place of adding, or requiring any upper bit removes the corresponding
freedom. The [integer and record comparison](https://github.com/medz/dartc/actions/runs/50699108602)
ran 87,109,129 iterations on each ARM64 host, with zero, one and 71
iterations checked separately. The Linux results beat C in both
modes for both representations. Both macOS comparisons for each
representation were inconclusive.

In the command parser the multiplier is selected at run time. Use
the fused form when all three inputs are resident in word registers.
The [native oracle](https://github.com/medz/dartc/blob/10c810ecbdd2d66fc00e782ec754f422867f9d22/.github/standalone-witness/startup/product.c) exercises
a guard page after the terminator and checks the parse result, status
and output cell. See `argument-proof.log` in the
[parser comparison](https://github.com/medz/dartc/actions/runs/50717125990). Each host ran
1,370,933 strings and 82,944 arithmetic checks. Pages were 4 KiB on
Linux and 16 KiB on macOS. The parser shrank from 236 to 232 bytes.
The functions that reuse the product or subtract it retained their
original lengths.

Each row below covers 1,327,541 repetitions. A negative change in
`startup.jsonl` means less time. All six Linux comparisons with the
parent cleared the spread test. The six macOS comparisons with the
parent were inconclusive. On macOS only the decimal and mixed hot
loops clearly beat C. Compare each control within its own run.

| Linux ARM64 input | Hot vs parent | Whole vs parent | Hot vs C | Whole vs C |
| --- | ---: | ---: | ---: | ---: |
| Decimal | −10.5% | −10.4% | −41.43% | −41.18% |
| Hexadecimal | −6.4% | −6.4% | +1.07% | +1.01% |
| Mixed | −8.5% | −8.5% | −24.75% | −24.71% |
