# What programs cost beside their work

Measured at [31c99ba68](https://github.com/medz/dartc/commit/31c99ba68) on an
Apple M3 Max, with Linux ARM64 in a virtual machine there. The times of the
[mechanisms](mechanisms/) are in their notes.

## Suspended calls and iterators

A list keeps a million and then three million of each. The difference in peak
memory, less the slot of the list, is what one keeps. macOS and Linux agree
within two bytes.

| Kept | Bytes | State in the C of the notes |
| --- | ---: | ---: |
| the `Iterable` of a `sync*` function with one argument | 41 | [16](mechanisms/lazy.md) |
| its iterator, before the first value or after it | 83 | [24](mechanisms/lazy.md) |
| an `async` call that waits and needs nothing afterwards, with its `Future` | 147 | [80](mechanisms/futures.md) |
| the same with a number that is used after the wait | 155 | |
| the same with two numbers and a list | 171 | |
| a paused subscription of an `async*` function that has not started | 345 | [56](mechanisms/streams.md) |
| the same after its first events | 447 | |
| a listener of a `StreamController` | 358 | |

A local that nothing reads after the wait takes no room. Each one that lives
takes its eight bytes, and the call has no more for a debugger or a stack trace.
A subscription also holds its zone, the callback and the state of the pause.

## Waiting

A thousand timers that are due between one second and 1.1 seconds after the start
end after 1.10 s. They take 8 M cycles on macOS and 3 ms of the processor on Linux
ARM64, where the program sleeps 96 times and makes 104 calls of the kernel in all.
One timer takes one second and less than 8 M cycles, which are those of starting.

## Errors, their text and traces

The bytes of a program that reads a list out of bounds, by what it does with the
error:

| What the handler does | Code, macOS ARM64 | File, Linux ARM64 |
| --- | ---: | ---: |
| there is none, and the program reports the error | 15,248 | 27,792 |
| tells that it caught one | 15,300 | 27,792 |
| prints the error | 15,724 | 28,304 |
| prints the invalid value of the error | 17,700 | 31,632 |
| compares the trace with `Error.stackTrace` | 17,388 | 31,120 |
| prints the trace | 17,644 | 31,632 |
| prints it if an argument asks for it | 17,968 | 32,144 |
| prints one from `StackTrace.fromString` | 15,908 | 28,816 |

An error that leaves `main` is reported with its text, so the first two hold what
makes it. The invalid value is a `num`, whose text can be that of a double.
A trace names functions. A program that reads one keeps their names, and no
program has positions in the source or other data for it.

An object of the program's own class that is thrown takes 9,452 bytes of code, and
8,884 if the function returns it.

A handler around all of `main` that prints the error, and one that reads the trace
too:

| Program | Code, macOS ARM64 | with a handler | with the trace |
| --- | ---: | ---: | ---: |
| prints one line | 320 | 8,476 | 17,092 |
| [text](mechanisms/text.md) | 17,488 | 17,956 | 20,188 |
| [utf8](mechanisms/utf8.md) | 28,300 | 28,684 | 31,960 |

## Services that a program does not name

| Program | Code, macOS ARM64 |
| --- | ---: |
| prints a line | 320 |
| prints whether a square root is below six | 8,660 |
| the same of a number from `Random(seed)` | 8,880 |
| the same from `Random.secure()` | 10,036 |
| prints one interpolation | 15,036 |
| joins texts with `+=` | 15,104 |
| joins them with a `StringBuffer` | 15,120 |
| prints an object without `toString` | 14,832 |
| prints a function | 14,792 |
| prints `Uri.base` | 30,432 |

The programs that take arguments hold the code that reads them and the collector.

## Type checks of covariant writes

dartc is itself a program with many lists and maps of narrower types than their
variables. For this table a compiler without the tests for
[covariant parameters](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13358-L13372)
that a hidden type argument needs built dartc once more, at
[ff3568597](https://github.com/medz/dartc/commit/ff3568597). Both built the same
bytes of a program with `package:html`, the median of seven runs.

| dartc | Code | Instructions | Cycles | Peak memory |
| --- | ---: | ---: | ---: | ---: |
| as it is | 11,307,368 | 59.4 G | 34.9 G | 400 MB |
| without the tests | 10,661,144 | 57.6 G | 34.0 G | 394 MB |

The tests are 5.7% of its code and 3% of its instructions. The compiler leaves one
out where [no object of the program](../ARCHITECTURE.md#general-dart-values) could
fail it.

## Two applications

| Program | Code / file, macOS ARM64 | File, Linux ARM64 / x64 | Build | Run |
| --- | ---: | ---: | ---: | ---: |
| `package:html` parses 59,532 bytes, finds all elements and reads the text | 700,888 / 1,297,334 | 1,417,888 / 1,419,192 | 8.6 s, 402 MB | 8.8 M cycles, 13.8 MB |
| `jsonDecode` of 970,693 bytes | 63,900 / 115,336 | | 1.6 s, 161 MB | 10.4 M cycles, 11.8 MB |
| the same and `jsonEncode` of the result | | | | 15.9 M cycles, 20.8 MB |
| `utf8.decode` of the same bytes alone | | | | 0.22 M cycles, 4.6 MB |

The page is the changelog of `dart_style` as `markdown` renders it. The JSON is
[a list of made-up people](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/archive/newsletter/20171103/big.json).
The cycles are those of one round out of 200, and the memory is the peak of all.

## The first lookup of a native asset

A program calls `add` of a library in `lib/` beside it once and prints the
result. The C does so with `dlopen` and `dlsym`. The cycles are those of the
whole program at fc77b9deb, the medians of 151 runs on macOS ARM64.

| Program | Cycles | Instructions |
| --- | ---: | ---: |
| dartc | 5.35 M | 11.88 M |
| C | 5.23 M | 11.29 M |
| C that also names the functions of the system that dartc does | 5.38 M | 12.03 M |

dartc names them to refuse another library that `DYLD_*` variables put in its
place and to tell why a library does not load. dyld binds each at the start.

## Building

The time and the peak memory of dartc for the program of a note, and of clang with
`-O2` for its caller and its kernel, on macOS. clang reads the C library from
disk, and dartc compiles the parts of its own that the program reaches.

| Note | dartc | clang |
| --- | ---: | ---: |
| [covariant](mechanisms/covariant.md) | 0.65 s, 109 MB | 0.09 s, 52 MB |
| [writes](mechanisms/writes.md) | 0.68 s, 109 MB | 0.09 s, 51 MB |
| [resolution](mechanisms/resolution.md) | 0.85 s, 113 MB | 0.09 s, 51 MB |
| [exceptions](mechanisms/exceptions.md) | 0.55 s, 107 MB | 0.07 s, 49 MB |
| [errors](mechanisms/errors.md) | 0.62 s, 109 MB | 0.10 s, 51 MB |
| [numbers](mechanisms/numbers.md) | 0.68 s, 109 MB | 0.10 s, 52 MB |
| [prefixes](mechanisms/prefixes.md) | 0.62 s, 109 MB | 0.10 s, 52 MB |
| [iteration](mechanisms/iteration.md) | 0.58 s, 108 MB | 0.09 s, 50 MB |
| [futures](mechanisms/futures.md) | 0.88 s, 113 MB | 0.09 s, 49 MB |
| [views](mechanisms/views.md) | 0.72 s, 113 MB | 0.09 s, 50 MB |
| [lanes](mechanisms/lanes.md) | 0.71 s, 107 MB | 0.08 s, 50 MB |
| [files](mechanisms/files.md) | 1.30 s, 154 MB | 0.08 s, 50 MB |
| [isolates](mechanisms/isolates.md) | 1.63 s, 151 MB | 0.09 s, 51 MB |
| [literals](mechanisms/literals.md) | 0.64 s, 109 MB | 0.09 s, 49 MB |
| [lookup](mechanisms/lookup.md) | 0.68 s, 109 MB | 0.11 s, 51 MB |
| [maps](mechanisms/maps.md) | 0.71 s, 110 MB | 0.10 s, 50 MB |
| [interpolation](mechanisms/interpolation.md) | 0.58 s, 96 MB | 0.10 s, 49 MB |
| [text](mechanisms/text.md) | 0.61 s, 95 MB | 0.10 s, 49 MB |
| [random](mechanisms/random.md) | 0.63 s, 97 MB | 0.08 s, 49 MB |
| [lazy](mechanisms/lazy.md) | 0.63 s, 96 MB | 0.07 s, 49 MB |
| [generator](mechanisms/generator.md) | 0.53 s, 108 MB | 0.07 s, 48 MB |
| [streams](mechanisms/streams.md) | 1.00 s, 121 MB | 0.08 s, 49 MB |
| [events](mechanisms/events.md) | 0.74 s, 112 MB | 0.09 s, 50 MB |
| [utf8](mechanisms/utf8.md) | 0.63 s, 110 MB | 0.10 s, 52 MB |
| [json](mechanisms/json.md) | 1.05 s, 121 MB | 0.13 s, 55 MB |

A build with a hook also compiles and runs the program of the hook. The hook of
[c_add](../test/hooks) compiles one file of C. The times are the medians of five
runs on macOS ARM64 and of three on Linux ARM64, where GCC stands in for clang,
while other builds ran.

| Build | macOS ARM64 | Linux ARM64 |
| --- | ---: | ---: |
| nothing kept | 8.41 s, 502 MB | 8.79 s |
| the compiled hook run again, as a file of the C has changed | 0.36 s | 0.24 s |
| the outputs of the hook reused | 0.22 s | 0.22 s |
| `--no-hooks`, with the library given by `--asset` | 0.18 s | |

Compiling the hook with `package:hooks` and `package:native_toolchain_c` takes
8.1 s of the first, and `cc` 0.04 s. `dart compile exe` takes 1.7 s for the same
hook, and `dart build cli` 1.4 s for the whole build.
