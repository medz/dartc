---
name: dartc-codegen-performance
description: Use by default before implementing or reviewing dartc features that change generated programs, including frontend and standard-library migration, code generation, runtime services and linking. Find faster machine code in hot functions, prove it equivalent to what dartc emits, make pub/ emit it for every program it applies to, and measure.
---

Speed is measured, never proved. Equivalence is proved, never measured. No step claims that code is optimal, and fewer instructions are not the goal: only measured time and bytes are.

dartc is a compiler, so a faster function counts only when `pub/` emits it from source, for every program that meets its conditions. A hand-written or agent-written function is a candidate that shows what to emit. It is never shipped, and the numbers measured for it are not dartc's numbers.

## 1. Baseline

At the parent commit, build the issue's program, `bench/programs` and the applications in `bench/run.dart` with `--require-ssa`. Record for each program:

- the whole file size and the text size;
- the run time and peak RSS on the target CPU.

Record what `tool/build.dart` reports: how long dartc takes to build itself, and how many bytes it writes. If a program is refused, record the diagnostic instead.

`dart run bench/compare.dart --with=/path/to/dartc <parent> <candidate> -- --require-ssa` does this for both commits from their own worktrees and builds, and step 7's timing. It runs `bench/programs` but not the applications. It reports how long a commit's dartc took to build only on the run that builds it; remove the comparison’s cached `build/dartc-…` executable in that worktree to measure again. Programs with the same bytes on both sides run once to check their output and are not timed, because nothing changed. Measure only with a compiler built from the commit: `dart run pub/dartc/bin/dartc.dart` loads the prebuilt `libdartc` in `pub/dartc/native`, which may be older.

### References

Every pull request that changes what `pub/` emits is held to the same bar: the code it adds is as small as hand-written AArch64 or the same program in C, and about as fast as the C program or faster. That holds for the runtime services it links as well as for the program's own functions.

For the issue's program, write the equivalent C, giving it the same allocation strategy, and build it with `clang -O2`. Where clang's code is not the best, write the AArch64 by hand. Record their text bytes and run time beside dartc's. They show what dartc must emit, and step 3 starts from them. Keep them out of the repository: write them in a scratch directory, and put only their numbers and their source in the measurement notes.

## 2. Hot functions

Build again with `--symbols`, profile on inputs that represent the workload, and keep the few functions that take most of the time. Read each one's instructions next to its LIR, looking for:

- values reloaded or spilled that could stay in registers;
- checks repeated on a path that already made them;
- branches and calls that do not depend on the function's inputs.

## 3. Candidate

Change the function's machine code freely. Its reference is the code dartc emits now, not a description of what the function should do. One candidate replaces one function. Under that scope:

- a call is a black box under AAPCS64, so the candidate makes the same calls, with the same arguments, in the same order;
- the candidate touches only the memory bytes the original touches;
- it adds no indirect jump and assumes a single thread.

A candidate may be timed in a copy of the executable, as long as nothing else in it changes. Drop it unless it beats the baseline under the rule in step 7, without growing the text.

## 4. Equivalence

The statement is the same for every function and is fixed before the work starts. For every state at entry in which the original returns, the candidate returns, and these caller-visible parts of the state match:

- x0 to x7 and d0 to d7 as results;
- x18 to x29 and the low 64 bits of d8 to d15;
- sp;
- memory outside the function's own frame;
- the sequence of calls.

Prove this in `formal/lean`, with bit-vector facts by `bv_decide`. Model only the A64 instructions the proof needs, in `formal/lean/dartc/aarch64`. If a candidate cannot be proved, it is dropped, even when it is faster.

## 5. Rule

Find the fact that made the candidate valid, and the stage of `pub/` that already knows it:

- a MIR rewrite in `dartc_optimize`;
- lowering, allocation or emission in `dartc_aarch64`.

The rule's conditions use only facts that stage has. It may use no fact about the whole program's heap, and it may not ask an earlier stage to run again. A rule whose effect comes from a tuned constant, threshold or budget is not a rule.

## 6. Proof bound to code

Use one of two forms, both run by `dart run tool/formal.dart`:

- **Rule.** A Lean theorem shows that every match that meets the conditions satisfies the statement of step 4. `tool/formal.dart` runs the `pub/` code on generated inputs, and Lean checks that each output is an instance of that rule.
- **Translation validation.** A Lean theorem shows that a checker accepts only outputs that satisfy the statement. `tool/formal.dart` runs the `pub/` code on generated inputs, and Lean's kernel decides the checker on each output. `formal/lean/dartc/aarch64/parallel_moves.lean` and `sequenceMoves` work this way.

A comment that names a proof does not bind it. Implement the rule in its `pub/` package, with a test of the package's public entry point. Conformance and fuzzing check whole programs.

## 7. Measure again

Build the same programs at the candidate commit. Time them on inputs that were not used to choose the candidate:

- Alternate baseline and candidate for 11 runs each.
- Run the baseline against itself the same way, as a control.
- A gain counts only if it exceeds the control's apparent gain by twice the run-to-run spread. Anything less is inconclusive.

Speed work may not grow program bytes. A pull request is not finished while dartc's code is larger than the references or slower than the C program for a reason that a rule could remove. For each program, report:

- the file and text bytes;
- the time with its spread, and peak RSS;
- the cases that got slower;
- the references' bytes and time beside dartc's.

Also report what `tool/build.dart` tells before and after, keeping compiler cost apart from program cost. A pull request that claims speed or size carries the `dartc-benchmark` block AGENTS.md describes, which `bench/compare.dart` prints. With `--conformance` it also runs co19 for both commits and lists every test whose result changed.

## Before pushing

Review has found these in generated programs; check them first.

- An algorithm without a proof bound through `tool/formal.dart`. Use the formal binding skill.
- A stress option that misses a case: `collectsAlways` must collect before the first allocation too, and after any state a region or a collection restores.
- An immediate at the edge of its field: a signed offset that equals the field's bound, a frame offset folded past it.
- A relocation that loses a carry: a page offset that one ADRP shares between accesses must stay within its page.
- A rewrite that one frame runs for every iteration while storage in that frame is still read.
- A store that a later store overwrites, and a block left without predecessors after a rewrite.
- A claim about bytes or time measured with a compiler that was not built from the commit.
