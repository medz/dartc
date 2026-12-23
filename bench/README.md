# Benchmarks

We compare executable size, peak memory use and elapsed time for the same programs compiled by dartc and the Dart SDK. With `build/dartc` built, run `dart run bench/run.dart` from the repository root. On Linux, measuring peak memory requires GNU `time` at `/usr/bin/time`.

`dart run bench/compare.dart --with=/path/to/dartc <before> [after] [-- <dartc options>]` compares two commits instead. It builds one native driver from this checkout, which builds each compiler from its own worktree under `.dart_tool/compare`. The Dart SDK prepares dependencies. [Independent answers](answers.dart) check program output. It reports what the build tool tells, then builds every program here with both. It times them alternately with the earlier commit against itself as a control. A gain counts only when it exceeds the control's by twice the spread. `--runs=<n>` sets the rounds, 11 by default, and `--conformance` adds co19 for both commits with every test whose result changed. Remove a commit's worktree with `git worktree remove` when it is no longer needed.

A program names its arguments on a first line `// Arguments: …`. `lists` and `kept` exercise the heap: lists given back when the calls that build them end, and old objects that come to name young ones.

[Native parallelism](parallel.md) records when threads pay and what
they cost.

[What programs cost beside their work](costs.md) has the time and memory of the
compiler for each mechanism, what suspended calls keep, and the bytes of errors,
traces and services.

[Split builds](split.md) compares a program that loads its features from files
with one that is a single file.

## Native references

[Native acceptance](../ARCHITECTURE.md#native-acceptance) applies to each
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
build/dartc "$work/program.dart" -o "$work/program"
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

On macOS ARM64, `dart_style` formatted its 82 library files and `markdown` rendered the formatter’s changelog. The small programs cover building and dropping lists, old objects refilled with young ones, prime sieving, tree allocation and the same integer sum with and without a record. Memory and time are medians of six runs.

| Program | Compiler | Size | Peak RSS | Time |
| --- | --- | ---: | ---: | ---: |
| dart_style | dartc | 3.59 MiB | 23.81 MiB | 161.96 ms |
| dart_style | Dart SDK | 9.57 MiB | 60.57 MiB | 122.53 ms |
| markdown | dartc | 1.13 MiB | 10.63 MiB | 67.24 ms |
| markdown | Dart SDK | 6.26 MiB | 16.53 MiB | 33.09 ms |
| kept | dartc | 16.27 KiB | 11.77 MiB | 18.34 ms |
| kept | Dart SDK | 5.45 MiB | 45.72 MiB | 109.63 ms |
| lists | dartc | 16.24 KiB | 1.48 MiB | 3.45 ms |
| lists | Dart SDK | 5.45 MiB | 13.89 MiB | 42.49 ms |
| record_sum | dartc | 16.25 KiB | 1.44 MiB | 1.96 ms |
| record_sum | Dart SDK | 5.45 MiB | 11.29 MiB | 32.89 ms |
| sieve | dartc | 80.55 KiB | 32.53 MiB | 171.32 ms |
| sieve | Dart SDK | 5.45 MiB | 78.21 MiB | 176.57 ms |
| sum | dartc | 16.24 KiB | 1.44 MiB | 1.97 ms |
| sum | Dart SDK | 5.45 MiB | 11.25 MiB | 34.04 ms |
| trees | dartc | 16.29 KiB | 7.44 MiB | 6.95 ms |
| trees | Dart SDK | 5.45 MiB | 51.39 MiB | 58.29 ms |
