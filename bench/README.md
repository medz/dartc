# Benchmarks

We compare executable size, peak memory use and elapsed time for the same programs compiled by dartc and the Dart SDK. With `build/dartc` built, run `dart run bench/run.dart` from the repository root. On Linux, measuring peak memory requires GNU `time` at `/usr/bin/time`.

`dart run bench/compare.dart --with=/path/to/dartc <before> [after] [-- <dartc options>]` compares two commits instead. It builds one native driver from this checkout, which builds each compiler from its own worktree under `.dart_tool/compare`. The Dart SDK prepares dependencies. [Independent answers](answers.dart) check program output. It reports what the build tool tells, then builds every program here with both. It times them alternately with the earlier commit against itself as a control. A gain counts only when it exceeds the control's by twice the spread. `--runs=<n>` sets the rounds, 11 by default, and `--conformance` adds co19 for both commits with every test whose result changed. Remove a commit's worktree with `git worktree remove` when it is no longer needed.

A program names its arguments on a first line `// Arguments: …`. `lists` and `kept` exercise the heap: lists given back when the calls that build them end, and old objects that come to name young ones.

[Native parallelism](parallel.md) records when threads pay and what
they cost.

[What programs cost beside their work](costs.md) has the time and memory of the
compiler for each mechanism, what suspended calls keep, and the bytes of errors,
traces and services.

[Native assets and build hooks](assets.md) has the first lookup of an asset, the
work of a hook and a build with hooks, with their controls.

[Split builds](split.md) compares a program that loads its features from files
with one that is a single file.

## Every day

`dart tool/daily.dart` compiles programs of real size with dartc and with the
Dart SDK in turns: those in [daily](daily), which use packages of others at the
versions of a lock file, commands of such packages, `dart_style` and dartc
itself. It also runs what both built. It shows the time, the processor time and
the peak memory of each, as medians of three rounds. It needs Linux and takes
about half an hour; `--only=sass,xml` measures some of the programs.

The [Daily](../.github/workflows/daily.yml) workflow runs it on `main` and keeps
the results of each day. What takes a tenth more than on the days before, and of
memory at least 2 MiB, is measured again and then told in an issue. Time is
compared as what dartc takes for each second that the SDK takes on the same
machine, and only with days on the same processor.

## The gate

On Linux x64, `dart tool/gate.dart` builds dartc and measures what no run
changes: the bytes of the compiler, of [hello](gate/hello.dart), of a [medium
program](gate/medium.dart), of every program here and of `dart_style`, and the
instructions that [DynamoRIO](https://dynamorio.org)
counts while each small program runs and while the
first two are built, once with an empty [cache](../README.md#the-cache) and
once `again` with what the first build left there. It needs gdb, gcc, curl, GNU
`time`, `nm`, `objdump` and `taskset`, and fetches DynamoRIO once. A program that
is counted may use one processor only. On several its threads would also count
how long they wait for each other, which moves with what else runs. So the gate
does not see when work on several threads gets slower: measure the time of a
change to it on several processors. How long the
compiler and `dart_style` take to build, and their peak memory, are shown and
never fail.

The sizes of the compiler and of `dart_style` are held without the empty places
between their tables, which [the map](../tool/map.dart) counts, and that of the
compiler also without its symbols. Where the tables fit moves with the numbers
that the classes get, so a file can grow or shrink, the compiler by some twenty
thousand bytes, for a change that adds nothing. The gate shows the sizes of the
files and the empty places too, and fails if the empty places grow by more than
64 KiB in the compiler or 4 KiB in `dart_style`. A release from before the map
is not compared with these two sizes. All other files are compared byte for
byte.

CI measures a pull request and the commit it joins. It fails if any file is
larger, if a program executes more instructions, or if a build executes or
allocates more than 0.5% more. The count of a build leaves out the functions of
the runtime that collect and refill the heap: when they run moves with the
sizes of what was allocated before, by several percent for a change of a few
lines. Their count is only shown, and the bytes allocated, which they follow
from, are held instead. A rise in the instructions of the build of `medium`
fails only if the build of `second`, another input of its size, rose too: an
input alone moves such a count by up to 0.5%. Peak memory and time show what
they cost.

The count of a program leaves out `lookupFrame`, with which a collection finds
the frame of each return address. It reads its table from the start of a slice of
the code, so shorter or longer code anywhere before a call moves what it takes.
The gate shows it as `frame lookups`, which may add 3% of all the instructions of
the program. All other code of a program may not take one more.

To accept a rise, add a file of your own to `gate/accepted`, named after the
change, with the reason and what the failed job prints:

```json
{"why": "…", "bytes": {"medium": 120}, "instructions": {"run medium": 900}}
```

The numbers say how much a value may grow over the commit that the change
joins, so changes merge in any order without a conflict. A file allows that
only in the commit that adds or changes it. A gain needs no file: the next
change is compared with it.

Small rises that each pass add up, so CI also compares a pull request with the
latest release. It fails if a change raises a value that is now more than what
the files added since the release allow: more bytes than that at all, or a
count more than 0.5% above it, or frame lookups that add more than 3% to the
program. Each release is measured once and becomes the new start.

Accepted rises add up too, so `gate/limits.json` holds the most bytes that the
compiler and each program may have. A change that makes one larger than its
limit fails, whatever it accepts: it has to take out as much as it adds. Once a
day CI writes the `lowest` size that main has had. A small program may not grow
over it. A program of 1 MiB or more, which are the compiler and `dart_style`,
has room over it: half of what it lost since it had `start` bytes, but at most
0.5% of its size.

A change may lower a limit but not raise one or set a new one. A file that has no
limit yet gets its size as one in the daily run. If a program of the gate is
itself changed, take its limit out, and the next run sets a new one.

Correct behavior may cost bytes. A rise that corrects a defect, or that a clause
of the language asks for, passes a limit if its file of accepted rises names the
issue or the clause:

```json
{"why": "…", "fixes": "#719", "bytes": {"dartc": 900}}
```

So may the compiler for a feature that the maintainer has granted a number of
bytes. `fixes` then tells which feature and how many.

Making a program faster is no such reason. The gate lists these rises, and the
daily run adds what the limit had no room for to its `loan`. `owed` is what main
uses of a loan. What main loses of that is paid back: the loan falls by as much
and is not lent again.

To judge a change before CI does, compare it with the commit it joins:

```sh
dart tool/gate.dart --against=origin/main
```

A run takes some six minutes on four processors. What was measured of a commit
is kept in `DARTC_MEASURE_CACHE`, `build/measure` by default, so a directory
that several checkouts share measures each commit once.

`--large` also counts what building the compiler and `dart_style` executes. It
takes some ten minutes more and never fails: run it when a change is meant to
move how long a large program takes to build, and leave it out otherwise.

To see where the instructions of a program go, read the counts that a run
leaves in `build/gate/<name>.counts`: a line for each block of code, with its
offset in the program, which `nm -n` turns into a function, and the
instructions it executed.

## Native references

[Native acceptance](../CONTRIBUTING.md#native-acceptance) applies to each
implementation that affects a generated program. Run on **macos-arm64**,
**linux-arm64** and **linux-x64**. Use a native machine and the compiler
built from the commit under review.

Write the same work in C and the hot path in assembly, with one caller for
both. Use AArch64 on ARM64 and x86-64 on x64. Match input, outputs, lifetime,
allocation, error checks, order, concurrency and external calls. Inspect the
optimized C to ensure it still does the work. Keep the controls in a scratch
directory and publish the sources and exact build commands with the results.

To reproduce a complete comparison locally from reviewed measurement
notes, build `build/dartc` from the current commit and run
`dart run bench/compare.dart --references HEAD^ bench/lists.md`. The
[example](lists.md) names the fenced blocks for the program, expected
stdout, common caller, C function and two assembly variants. Only run
trusted notes. The tool builds the sources in a temporary directory, checks
the executable and measures it. A first line `// Arguments: …`
gives the input of all the programs. If dartc refuses the program, the
tool reports the refusal and measures the controls alone. The linker drops functions that a control does not call.

For a directory it runs all the notes in it. The [mechanisms](mechanisms/)
are fixed targets for what general code has to do well:

```sh
dart run bench/compare.dart --references HEAD^ bench/mechanisms
```

| Notes | Work |
| --- | --- |
| [dispatch](mechanisms/dispatch.md) | one call site with receivers of three classes |
| [generic](mechanisms/generic.md) | one container of integers and of objects |
| [closure](mechanisms/closure.md) | a loop that calls a capturing closure |
| [links](mechanisms/links.md) | a search tree built, walked and dropped |
| [nullable](mechanisms/nullable.md) | `int?` and `double?` stored, passed and returned |
| [pairs](mechanisms/pairs.md) | a growable list of pairs of integers |
| [record types](mechanisms/record_types.md) | the type of three points with reference fields |
| [exceptions](mechanisms/exceptions.md) | objects thrown through eight calls and caught by class |
| [maps](mechanisms/maps.md) | counting by integer and by string |
| [text](mechanisms/text.md) | lines of text with numbers in a `StringBuffer` |
| [generator](mechanisms/generator.md) | a loop over a `sync*` function |
| [covariant](mechanisms/covariant.md) | writes checked against the element type of a list |

These notes measure what the libraries have to do. Their C does the same work
with the same checks. Each has its native measurements, with what is known of
the cause where dartc needs more than the C. Where an assembly author would write other code than the compiler of C
does, there is an assembly control too, with its own table. The others show the
hot loop of the C, or how little of the time is not that of the kernel, of the
allocator or of a library. A program with several lines of arguments has an
answer and a table for each. The C of [compression](mechanisms/compression.md)
needs zlib with its header.

A kernel of C marks its hot functions with [`HOT`](mechanisms/control.h) if the
assembly replaces only those. Then the two share the rest of it, and the
assembly control compiles the kernel with `-DASSEMBLY`. Without a mark the
assembly is the whole kernel.

| Notes | Work |
| --- | --- |
| [elementary](mechanisms/elementary.md) | the ten elementary functions of `dart:math` |
| [errors](mechanisms/errors.md) | an error read, rendered, thrown again and traced |
| [prefixes](mechanisms/prefixes.md) | `startsWith` with a text and with a class of the program |
| [numbers](mechanisms/numbers.md) | equality and keys of `int` and `double` |
| [iteration](mechanisms/iteration.md) | a loop over a list and over an iterator of the program |
| [lazy](mechanisms/lazy.md) | `sync*` functions that are dropped early |
| [futures](mechanisms/futures.md) | functions that await a value, a future and an error |
| [streams](mechanisms/streams.md) | an `async*` function read, left and paused |
| [events](mechanisms/events.md) | microtasks, timers and errors of a zone |
| [literals](mechanisms/literals.md) | list and map literals with a spread and a repeated key |
| [lookup](mechanisms/lookup.md) | misses, collisions, growth and iteration of a map |
| [interpolation](mechanisms/interpolation.md) | short texts of numbers and of objects |
| [random](mechanisms/random.md) | draws from seeded generators |
| [writes](mechanisms/writes.md) | writes to an exact, a widened and a varying list |
| [erased](mechanisms/erased.md) | lists behind `Object` |
| [ranges](mechanisms/ranges.md) | `setRange` from one byte to a mebibyte |
| [views](mechanisms/views.md) | typed views, words, external bytes and copies |
| [lanes](mechanisms/lanes.md) | vectors of four numbers, and copies from memory of C and to it |
| [utf8](mechanisms/utf8.md) | UTF-8 whole, in parts and with wrong bytes |
| [json](mechanisms/json.md) | JSON decoded, revived and encoded |
| [resolution](mechanisms/resolution.md) | `Uri.base` and references to a URI |
| [weak](mechanisms/weak.md) | weak references, `Expando` and `Finalizer` |
| [files](mechanisms/files.md) | files read, links followed and paths missing |
| [processes](mechanisms/processes.md) | children and their two streams |
| [sockets](mechanisms/sockets.md) | connections, messages and a stream on loopback |
| [tls](mechanisms/tls.md) | connections, messages and a stream under TLS |
| [watching](mechanisms/watching.md) | events of a watched directory |
| [compression](mechanisms/compression.md) | gzip of small and of sustained input |
| [tracing](mechanisms/tracing.md) | `Timeline.timeSync` without a tool |
| [isolates](mechanisms/isolates.md) | messages copied and moved, and isolates that start |
| [handles](mechanisms/handles.md) | messages that C posts and handles that it keeps |
| [retained](mechanisms/retained.md) | a growing list, a queue and slots that are replaced |
| [packages](mechanisms/packages.md) | package URIs with and without a configuration |

Each of the notes derives its output, and tells which checks and calls remain
in the C. Those of the first table checked this for the three targets with
clang 21, and all with assembly say where it differs.
The controls take memory in order from [one reservation](mechanisms/control.h)
and check its limit. They give it back when the objects of a round are dead.
They have no collector, and an object names its class only where the program
depends on it.

For custom callers, with the two controls and an independent expected stdout file
in `$work`, run the following at the candidate commit. Set `base` to the
revision before the change. This comparison times three programs at one
revision. The separate revision comparison above measures the change.

```sh
build/dartc build "$work/program.dart" -o "$work/program"
"$work/program" > "$work/observed" && cmp "$work/expected" "$work/observed"
clang -O2 -g0 -fwrapv "$work/caller.c" "$work/kernel.c" -o "$work/c"
clang -O2 -g0 "$work/caller.c" "$work/kernel.s" -o "$work/assembly"
dart run bench/compare.dart --references "$base" "$work/program" "$work/c" \
  "$work/assembly" "$work/expected"
```

Arguments after the expected file go to all programs. Options after `--`
describe how the Dart program was built. The runner checks exit status and
exact stdout on warmup and every timed launch. It alternates the order within pairs and rotates the programs
with a second copy of C as a noise control. The table reports file and text
bytes, median elapsed time including process launch, spread and peak RSS.
Lengthen short workloads and measure the hot work separately. Report the
CPU, OS, tools, flags, input and repetitions. Show each loss and inconclusive
case. A speedup needs the control and spread test above.

## Expected outputs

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

## Results

What programs compiled by [f28baddf7](https://github.com/medz/dartc/commit/f28baddf7), by dartc 0.7.0 and by the Dart SDK 3.14 take on macOS ARM64. dartc 0.7.0 was the last release with the earlier compiler. `dart_style` formats its 82 library files and `markdown` renders the formatter’s changelog. The small programs cover building and dropping lists, old objects refilled with young ones, prime sieving, tree allocation and the same integer sum with and without a record. All print the same. Memory, time and cycles are medians of eleven alternating runs.

| Program | Compiler | Bytes | Peak RSS | Time | Cycles |
| --- | --- | ---: | ---: | ---: | ---: |
| dart_style | dartc | 5,762,552 | 22.7 MiB | 121.2 ms | 415.9 M |
| | dartc 0.7.0 | 4,023,192 | 26.6 MiB | 132.7 ms | 458.0 M |
| | Dart SDK | 10,033,072 | 54.2 MiB | 120.8 ms | 404.3 M |
| markdown | dartc | 854,106 | 5.0 MiB | 26.6 ms | 81.7 M |
| | dartc 0.7.0 | 1,166,186 | 14.1 MiB | 51.2 ms | 166.1 M |
| | Dart SDK | 6,569,296 | 16.8 MiB | 36.4 ms | 101.6 M |
| kept | dartc | 16,662 | 7.7 MiB | 24.8 ms | 74.0 M |
| | dartc 0.7.0 | 33,142 | 13.1 MiB | 53.0 ms | 177.1 M |
| | Dart SDK | 5,715,664 | 45.3 MiB | 110.3 ms | 372.3 M |
| lists | dartc | 16,631 | 1.5 MiB | 6.4 ms | 8.7 M |
| | dartc 0.7.0 | 33,143 | 1.5 MiB | 8.7 ms | 17.7 M |
| | Dart SDK | 5,715,664 | 13.8 MiB | 44.7 ms | 133.1 M |
| record_sum | dartc | 49,644 | 1.5 MiB | 5.5 ms | 5.5 M |
| | dartc 0.7.0 | 131,756 | 6.2 MiB | 31.6 ms | 97.4 M |
| | Dart SDK | 5,715,664 | 11.1 MiB | 37.2 ms | 103.9 M |
| sieve | dartc | 16,647 | 5.4 MiB | 75.2 ms | 254.2 M |
| | dartc 0.7.0 | 98,903 | 36.1 MiB | 155.5 ms | 542.3 M |
| | Dart SDK | 5,715,664 | 78.0 MiB | 178.0 ms | 618.3 M |
| sum | dartc | 49,637 | 1.5 MiB | 5.7 ms | 5.5 M |
| | dartc 0.7.0 | 131,749 | 1.7 MiB | 19.8 ms | 57.5 M |
| | Dart SDK | 5,715,664 | 11.1 MiB | 36.5 ms | 103.3 M |
| trees | dartc | 16,663 | 10.6 MiB | 24.9 ms | 73.4 M |
| | dartc 0.7.0 | 98,903 | 34.1 MiB | 52.2 ms | 168.7 M |
| | Dart SDK | 5,715,664 | 51.3 MiB | 58.9 ms | 183.8 M |

Each time has about 4 ms in it for starting the program from the script that measures.

What the compilers themselves take, the medians of three builds, while other work ran. dartc 0.7.0 comes as a library that a small program loads, so its rows have the start of that in them.

| Build | Compiler | Time | Peak RSS |
| --- | --- | ---: | ---: |
| dart_style | dartc | 38.8 s | 1,910 MiB |
| | dartc 0.7.0 | 16.4 s | 1,321 MiB |
| | `dart compile exe` | 6.1 s | 409 MiB |
| markdown | dartc | 2.6 s | 245 MiB |
| | dartc 0.7.0 | 3.6 s | 415 MiB |
| | `dart compile exe` | 1.1 s | 139 MiB |
| itself, once | dartc | 122.9 s | 4,120 MiB |
| | dartc 0.7.0 | 52.8 s | 2,375 MiB |

| Distribution | dartc | dartc 0.7.0 |
| --- | ---: | ---: |
| Archive for macOS ARM64 | 4,547,396 | 5,037,864 |
| Compiler that it built of itself | 18,074,614 | 16,762,710 |

A large program is where dartc has lost: `dart_style` has 43% more bytes than from 0.7.0, and it and the compiler take 2.3 times as long to build.

At [b197b7efe](https://github.com/medz/dartc/commit/b197b7efe) `dart_style` has 4,991,000 bytes, 24% more than from 0.7.0, and the compiler that dartc built of itself has 16,843,430, 0.5% more. A build of `dart_style` executes 8% fewer instructions than at c5fb2b6f5 and takes 30.7 s there against 34.6 s, the medians of three alternating builds, about twice the 15.1 s of 0.7.0 on the same day. The program formats in 2% fewer cycles. The sections of `dart_style` differ as follows, where the first column is of c5fb2b6f5:

| Section | Before | After | 0.7.0 |
| --- | ---: | ---: | ---: |
| Code | 3,361,084 | 2,860,492 | 2,699,388 |
| Constants without addresses | 1,686,200 | 1,473,452 | 771,060 |
| Constants with addresses | 624,600 | 632,792 | 523,488 |

The constants without addresses are texts, 0.54 MB of which 0.31 MB are their units, the tables of live references at calls with 0.3 MB, the names for stack traces with 0.15 MB, and those of handlers. A quarter of the time of the build is the collector's.
