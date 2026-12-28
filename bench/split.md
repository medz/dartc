# Split and whole builds

[The program](split/app.dart) has two features. `read` decodes a line of JSON.
`format` parses a source file with `package:analyzer`, which is most of the
code. `--split` puts them in modules that the program maps when it needs them.
How that works is in [the architecture](../ARCHITECTURE.md#features-loaded-while-a-program-runs).

Bytes of the executable at the start, and of all files:

| Target | Whole | Split, at the start | Split, all files |
| --- | ---: | ---: | ---: |
| macOS ARM64 | 4,876,085 | 1,231,701 (25%) | 5,087,650 |
| Linux ARM64 | 5,622,112 | 1,640,864 (29%) | 5,587,220 |
| Linux x64 | 5,511,440 | 1,591,712 (29%) | 5,275,924 |

About 1 MB of the start is not its own code. The tables for calls that several
classes answer cover the whole program, and so do the texts of all types.

Medians of 40 runs in microseconds. The second use is the next one in the same
process. `control` is a C program that gets a function of one line with
`dlopen` and `dlsym`, so it has the cost of loading without that of the work.

| Files in memory | Program | Start | `read`, first | second | `format`, first | second |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| macOS ARM64 | split | 1,659 | 184 | 1 | 1,406 | 647 |
| | whole | 1,671 | 62 | 2 | 1,324 | 640 |
| | control | 1,515 | 150 | 19 | | |
| Linux ARM64 | split | 282 | 79 | 11 | 1,155 | 702 |
| | whole | 386 | 30 | 12 | 1,084 | 693 |
| | control | 282 | 23 | 1 | | |

| Files not in memory | Program | Start | `read`, first | `format`, first |
| --- | --- | ---: | ---: | ---: |
| macOS ARM64 | split | 89,109 | 128,705 | 172,776 |
| | whole | 111,015 | 448 | 2,854 |
| | control | 72,729 | 70,351 | |
| Linux ARM64 | split | 1,062 | 340 | 2,289 |
| | whole | 2,062 | 298 | 1,484 |
| | control | 373 | 119 | |

macOS checks a new signed file when it is first mapped, which takes longer
than all else here. The C library pays for one file and `read` for two. On
Linux the split program starts in about half the time if the files are not in
memory. The first use of a feature then costs what the start saved.

Resident memory in KiB after each step on Linux ARM64, with files in memory:

| Program | `read` | `format` | again |
| --- | ---: | ---: | ---: |
| split | 3,580 | 13,652 | 14,196 |
| whole | 3,720 | 10,224 | 12,228 |

So a split program saves bytes and time at the start, and takes more memory once
it uses all.

## Method

Commit after 911800f7, on a 14-core M3 Max with macOS 27.3. Linux ARM64 ran in
a container on that machine. Linux x64 ran there under emulation, so only its
sizes count, and its times are left out. The starts on macOS with files in
memory come from 300 launches in turn by a C program, and the others from
[the runner](split.dart). `--split` builds the program with

```sh
dart run pub/dartc_command/bin/dartc.dart build bench/split/app.dart -o out/split --split
```

The runner takes a directory with `split`, `whole`, `source.dart` to parse, and
`control` with `control.so`, which [control.c](split/control.c) tells how to
build. For Linux, build the runner with dartc too.
