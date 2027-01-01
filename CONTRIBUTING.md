# Contributing to dartc

Thank you for helping. A small program that dartc compiles wrongly, refuses
or makes slower than it should is one of the most useful contributions.

- [Report a bug or ask for a feature](https://github.com/medz/dartc/issues/new/choose).
- [Report a vulnerability](SECURITY.md) privately.
- Read the [architecture](ARCHITECTURE.md) before changing the compiler.
- Everyone who takes part follows the [code of conduct](CODE_OF_CONDUCT.md).

## Scope

dartc compiles Dart ahead of time to executables, object files, static
libraries and shared libraries, with no C compiler or linker. It follows the
Dart 3.14 language. JavaScript interop and `dart:mirrors` are out of scope.
The [issues](https://github.com/medz/dartc/issues) hold what is not done.

## Set up a checkout

You need a Dart SDK, 3.14 or later.

```sh
git clone https://github.com/medz/dartc.git
cd dartc
git submodule update --init third_party/language third_party/co19
dart pub get
```

On Linux, `test/tls_test.dart` also needs `valgrind`.

Run the last command again whenever dependencies change.

| Command | What it does |
| --- | --- |
| `dart analyze --fatal-infos` | Analyzes the workspace. |
| `dart test` | Runs the tests of the product. Each package in `pub/`, and `fuzz/`, has its own. |
| `build/dartc test pub/dartc*/test` | Runs the tests of the packages with the dartc of the checkout, as CI does without a Dart SDK. The latest release builds that dartc, so the sources can only use what it compiles. `DARTC="$PWD/build/dartc"` lets the tests start it. |
| `dart test --tags native` | Runs what every supported host must pass. It takes less than half the time with a compiler that is built once: `dart tool/build.dart --checkout=. --for-tests build/dartc`, and `DARTC="$PWD/build/dartc"` for the tests. |
| `dart test -P conformance` | Runs co19. `CO19_SHARD=0/16` selects the first of 16 workers. The host needs IPv6 and DNS. The Conformance workflow runs it every week, and by hand on any branch. |
| `dart run tool/co19_report.dart <report.json>` | Totals the JSON reports of co19. |
| `dart run tool/sdk_tests.dart [<test>...]` | Runs the [tests of the Dart SDK](#tests-of-the-dart-sdk) for the standard libraries, on Linux. |
| `cd fuzz && dart run dartc_fuzz --seconds 600` | Looks for programs where dartc and the official `dart` differ. |
| `cd pub/dartc && DARTC=<dartc> dart test` | Runs the tests of the published package, which starts that dartc. |
| `dart tool/build.dart --checkout="$PWD"` | Builds `build/dartc`. See [building dartc](README.md#build-dartc-from-a-checkout). |
| `dart tool/build.dart --checkout=. --for-tests --stress=8 build/dartc` | Builds a dartc whose programs collect garbage all the time, to run the tests with after a change to the collector. The Stress workflow does it every day. |
| `dart tool/build.dart --checkout=. --for-tests --shares=all build/dartc` | Builds a dartc whose programs share code between all type arguments, to run the tests with after a change to generic functions. The Stress workflow does it every day. |
| `dart run bench/compare.dart --with=<dartc> <before> [after]` | Compares bytes and time of two commits. See [benchmarks](bench/README.md). |
| `dart --enable-asserts tool/map.dart <source.dart> -o <output>` | Takes the arguments of dartc and also writes `<output>.map`, which tells what every byte of it holds. It prints the bytes of each package. |
| `dart tool/gate.dart` | Measures the bytes and instructions that CI guards, on Linux x64. See [the gate](bench/README.md#the-gate). |

## Where things are

The [repository layout](ARCHITECTURE.md#repository-layout) describes every
directory. In short:

- `pub/` is the compiler. Each package there has one responsibility and is
  used through its documented entry points. `pub/tls` is not part of the
  compiler, and depends on nothing in it. The `dart:` libraries use it.
- `third_party/language` pins the language specification and the adopted
  feature specifications. `third_party/co19` pins the conformance suite.
- `test/` tests what users see. `bench/` measures it.

## What decides behavior

dartc is an independent implementation. Agreement with the official `dart`
does not make a result correct, and a difference does not make it wrong.

| Question | Authority |
| --- | --- |
| The language | A normative clause of `specification/dartLangSpec.tex`, or an adopted feature in `accepted/`, in the pinned checkout. Keep its conditions, including any freedom it leaves to implementations. |
| A library | Its declaration in [`interface`](pub/dartc_libraries/interface) and what the [public documentation](https://github.com/dart-lang/sdk/tree/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib) of the Dart API says about it. |
| C callers and FFI | The C ABI of the target and `dart_api_dl.h`. |

The documentation site, SDK examples and the output of the official `dart`
describe one implementation. Where the official `dart` differs from the
specification, an issue decides what dartc does, and the test program says
why on a line that starts with `// official:`.

## Design rules

- **Design from the language.** Start with a program, its caller and what
  they can observe. How another implementation represents values, calls,
  errors or its runtime is not a reference, and ports of its internals are
  declined.
- **Pay only for what the program needs.** Generated code carries only what
  the language requires of the program being compiled.
- **Refuse what is not supported.** Report it with its position as
  `not supported yet: …`. Never emit code that may be wrong.
- **Correctness is independent of optimization.** It never rests on a pass
  having run or on facts about the whole program's heap.
- **Stages are one-way.** Every stage ends for a stated reason, never by a
  budget or timeout, and no later stage asks an earlier one to run again.
- **No speculative code.** Add code with the feature that uses it, and delete
  what a change replaces in that same change.
- **All targets together.** A shared capability arrives on macOS ARM64, Linux
  ARM64 and Linux x64 at once, with its
  [native parallel](ARCHITECTURE.md#native-parallelism) behavior: both the
  work that may run in parallel and the work that must stay serial. See
  [native acceptance](#native-acceptance).
- **Speed first, with no loss of size or memory.** Where a program is slower
  from dartc than from the Dart SDK, find out why and get ahead of it. Optimized
  C is a reference, and the gaps to it are recorded.

## Tests

A capability is supported once its required tests run. A skip or a refusal
cannot show that.

| What is tested | Where |
| --- | --- |
| The language | co19, through `test/conformance_test.dart`. A run-time test passes by exiting normally, and an asynchronous one also by saying that it finished; a static error test by being refused at a marked line. |
| Decisions and regressions | `test/programs`: decisions against the official `dart`, each with its `// official:` line, and programs that fuzzing found. Each prints what its `.out` file holds. |
| The command and C callers | The other tests in `test/`. An object test names the functions that the compiler must build. |
| A package | `pub/<package>/test/`, through the documented entry points of the package. |

Tests tagged `native` hold on every supported host: they run the ordinary
command, execute what it builds and call the named functions from C. The SSA
verifier runs whenever asserts are on, as in every test. Timing does not
belong in tests.

### Native acceptance

A capability holds on a host once its evidence comes from that host:

| Claim | Evidence |
| --- | --- |
| An executable works | Build and run it. Check the target, the output and the exit code. |
| A library works | Link or load it in a caller of its own with the generated header, and call every export. |

Bytes that another host built only show that builds agree, and an emulator only
shows behavior. A skipped fixture or a symbol that nobody calls shows nothing. What
only one system has needs the hosts of that system, on both architectures.

CI runs for a pull request what its changes can break. What passed on ARM64,
macOS or Windows, and the gate, does not run again until the pull request changes
something other than documents, so merge `main` when it is needed.
[The workflow](.github/workflows/ci.yml) lists what runs where.

`test/code_rules_test.dart` checks the rules that a machine can check:
dependencies between packages, citations of the pinned specification, and
the length of files and functions.

### Upstreams

`third_party` pins commits of other repositories. Once a day the
[Upstreams](.github/workflows/upstreams.yml) workflow compares each with the
default branch of its upstream. Only changes below the directories that dartc
reads count, which `tool/upstreams.dart` lists with the reason: the
specification and the adopted features of the language, and the tests of co19
that the conformance run takes.

An upstream with such changes has one open issue with the label
`upstream update`. It names the commit to pin, the commits to take and where
they change files, and it is rewritten as the upstream goes on. It closes once
`main` pins a commit that has them all. Closing it as not planned keeps it
closed until the upstream has more.

### Tests of the Dart SDK

The Dart SDK has tests of the language and of its standard libraries, which show
where dartc differs. They do not say who is right. `tool/sdk_tests.dart`
downloads those of the latest stable release and runs them, and this repository
holds no copy.

The [SDK tests](.github/workflows/sdk-tests.yml) workflow looks for a new
release once a day and runs the tests that changed. A change to a library on
`main` runs the tests of that library, one to the front of the compiler those of
the language, and both those that failed last and have an issue. Before a minor
or major release, all of them run by hand on the commit to release, as
[Releases](#releases) says.

A failure that the official `dart` shares on the same host counts for neither
side. Any other gets an issue with the label `needs verdict`. A test has one
issue for good: the work on it happens there, and no second issue replaces it.
To judge it, find what the [authority](#what-decides-behavior) says:

| Verdict | When | Then |
| --- | --- | --- |
| `defect` | dartc breaks the specification or the documentation. | Fix it in a pull request that names the issue with `Fixes`. To leave it for later, add the verdict: the issue stays open without the label until the test passes. |
| `detail` | Neither of them says what the test expects. | dartc keeps what is smaller, faster or clearer. The issue closes with the reason. |
| `upstream` | The test contradicts one of them. | Nothing changes here. The issue closes with the reason. |
| `absent` | The test needs what dartc leaves out. | Nothing changes here. The issue closes with the reason. |

A verdict is an entry of `tool/sdk_tests/verdicts.json` with the digest and the
failure of the issue. A failure that quotes what dartc may change, such as the
frames of a stack trace, is cut there and ends with `…`. `basis` links the
clause or the comment that decides. A verdict ends when the test or its first
failure changes, and the issue of the test opens again, as it does for a test
that passed and fails again. Remove the entry of a test that passes.

The report gives for the language and for each library the share that passes of
the tests that apply: those that pass, the defects and those not judged yet.

## Changes to speed, size or compile time

CI fails a pull request if a file that dartc writes grows by one byte, or if
a count of executed instructions rises by more than 0.5%. [The
gate](bench/README.md#the-gate) says what it measures and how to accept a rise
that has a reason. It does not time anything, so measure on your own machine
and put the numbers in the pull request:

- what `tool/build.dart` reports before and after: how long dartc takes to
  build itself and how many bytes it writes;
- for generated code, the file bytes, text bytes, time with its spread and
  peak RSS of the affected programs, from
  `dart run bench/compare.dart --with=<dartc> <before> <after>` with a
  compiler built from each commit;
- the same programs compiled by the Dart SDK, as `dart run bench/run.dart`
  does for those in `bench/programs`;
- where it tells what is left to gain, the same work in optimized C, and in
  assembly where an author would write other code than the C compiler does, as
  [native references](bench/README.md#native-references).

A gain counts when it exceeds what the earlier commit shows against itself
by twice the spread of the runs. Report the cases that got slower too. A
loss on one workload or host is not offset by a gain on another, and a
change for speed may not add bytes.

An optimization is a rule in the stage that knows the fact it rests on. It
applies to every program that meets its conditions. A constant tuned for a
benchmark, or code for one program, is not a rule.

Reviews of generated code have most often found these:

- a stress option that misses a case, such as a collection before the first
  allocation;
- an immediate at the edge of its field, or a frame offset folded past it;
- a page offset shared between accesses that leaves its page;
- a rewrite that runs once per iteration while its frame's storage is still
  read;
- a store that a later store overwrites, or a block left without
  predecessors;
- measurements taken with a compiler that was not built from the commit.

## Commits and pull requests

- Branch from `main` as `<type>/<name>`, for example `fix/linux-stack-guard`.
- Write [Conventional Commits](https://www.conventionalcommits.org/):
  `fix(linker): …`, `perf(optimize): …`, `docs(bench): …`. The scope is the
  package or area. Pull requests are squashed, so the title becomes the
  commit.
- Keep a pull request to one change. Say which program or caller needs it,
  what it replaces and how you checked it.
- `dart analyze --fatal-infos` and `dart test` pass before review. CI runs
  the tests on every supported host.
- A change of what programs observe, such as which values are equal or the text
  of a type, also passes the parts of co19 about it before it is merged. CI does
  not run co19 for a pull request. Say which parts ran.
- Tell of a change that users see in a file of its own,
  `changes/<name of the change>.md`. A release gathers these files into a
  section of [CHANGELOG.md](CHANGELOG.md), which is also its release page.
  - One item is one line: what changed for the user, in bold, then at most two
    sentences and the link to the issue or pull request.
  - Group items under `### ⚠️ Breaking changes`, `### 🌍 Platforms`,
    `### ✨ New`, `### ⚡ Speed`, `### 📦 Size`, `### 🧠 Memory`, `### 🐛 Fixes`
    and `### 🚧 Known issues`, in this order, without empty groups.
  - `dart tool/release_notes.dart --collect <version> <date>` writes the section
    and removes the files. It may then start with one sentence that sums up the
    release. A minor or major release follows it with a table of measured sizes
    and times, before and now.

## Releases

A release is a tag on a commit of `main`, which always holds the next version,
or of a maintenance branch. No other branch lasts.

1. A patch release may carry fixes and improvements. Read what `main` has had
   since the last release: a breaking change needs a minor or major release.
2. A pull request sets the version in `pub/dartc/pubspec.yaml` and gathers
   `changes/` into its section of [CHANGELOG.md](CHANGELOG.md).
3. Once it is merged, run CI, Conformance, SDK tests and Release by hand on
   `main`, which runs every suite on every host and packages the commit. Each
   run names its commit. If `main` has moved past the one to release, run them
   on a temporary branch at that commit and delete the branch afterwards.
4. When they pass, push the tag `v<version>` to that commit. It publishes what
   Release packaged: first the files here, as a prerelease and never changed
   again, then the package, then the release as the latest. If they fail, fix `main` and release a later commit, with
   what `changes/` then holds added to the section.

### Earlier versions

The latest minor version gets every fix until the next one is released. After
that, a version gets only fixes for security problems, crashes and wrong
results, for this long:

| Versions | Maintained after the first release of the next minor version |
| --- | --- |
| Before 1.0 | 4 weeks |
| From 1.0 | 8 weeks |
| The last minor version of a major one, from 1.0 | 6 months |

Features, breaking changes and improvements of speed or size go only to `main`.
Making good a loss of speed is a fix.

A version is released from `main` until `main` has a breaking change. If it
needs a fix after that, it gets the branch `v<major>.<minor>`, made from its
last tag:

- A fix goes to `main` first, by pull request. Once it is merged,
  `git cherry-pick -x` it onto each branch that has the problem, the newest
  first, with its file in `changes/`. That keeps its author. Run the tests that
  concern it and push, without a pull request. Branches are never merged into
  each other.
- A problem that only an earlier version has is fixed on its branch.
- A push to the branch starts no checks. Run CI by hand on it, and fix there
  what fails.
- Before a release, list the fixes that `main` has and the branch does not, and
  decide on each. Push the commit that sets the version to the branch, then go
  on as for `main` from step 3.
- After the release, the next pull request to `main` adds its section to
  CHANGELOG.md there and removes the files in `changes/` that it covers.
- When a version is no longer maintained, release or drop what its branch has
  since the last tag, then delete the branch. The tags stay.

Contributions are under the [MIT license](LICENSE).
