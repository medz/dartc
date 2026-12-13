---
name: dartc-codegen-performance
description: Use by default before implementing or reviewing dartc features that change generated programs, including frontend and standard-library migration, code generation, runtime services and linking. Find faster machine code in hot functions, prove it equivalent to what dartc emits, make pub/ emit it for every program it applies to, and measure.
---

Start from the observable Dart program, the pinned language and public API,
and the ABI. Design independently in `pub/`. Files named in `src/` identify
callers and code to delete. A VM layout or an algorithm ported to a new
representation cannot justify a design. See [native acceptance](../../../ARCHITECTURE.md#native-acceptance).

Measure speed and prove equivalence. A faster function counts only when the
compiler emits it from source for every program that meets its conditions.
A hand-written candidate shows what to emit. Never ship it as a special case
or report its measurements as dartc results.

## 1. Baseline

Before editing, build the issue's complete program, `bench/programs` and the
applications in `bench/run.dart` at the parent commit. Read that compiler's
`--help` for its strict SSA flag. Run with `--report-backend` twice, first
with default selection and then with that flag. Repeat with the candidate's
own strict flag (currently `--only-ssa`). For mixed code and native libraries
require the named SSA bodies and run their callers. Record the actual
backend for each result. A fallback is a migration baseline only. Measure
both of the following on macOS ARM64, Linux ARM64 and Linux x64.

- the whole file size and the text size;
- the run time and peak RSS on the target CPU.

Check the target independently of the backend. Run the CLI once without
`--target` and verify the reported host. For an API comparison, pass
`CompileOptions(target: hostTarget!)` on a supported host. Inspect the
image format and machine before execution. A Linux run needs ELF for
the matching architecture. When testing API defaults, also omit the target
and report what was produced. See [target selection](../../../README.md#supported-platforms).

Record what `tool/build.dart` reports: how long dartc takes to build itself, and how many bytes it writes. If a program is refused, record the diagnostic instead.

Use `dart run bench/compare.dart --with=/path/to/dartc <parent> <candidate> -- --only-ssa`
for step 7 when both compilers accept that option. Across a flag rename,
check each strict build separately and compare the default builds with
their backend reports. The tool builds each commit in its own worktree.
It runs `bench/programs`. Run the applications separately. It reports build
time on a fresh build. To measure again, remove the comparison's cached
`build/dartc-…` executable in that worktree. Programs with identical bytes
run once to check output and need no timing. Use a compiler built from the
commit. The bundled `libdartc` used by `dart run pub/dartc/bin/dartc.dart`
may be older.

### References

Every implementation affecting generated code, including a library, runtime
service or linker, needs **both** equivalent hand-written C and hand-written
assembly on each applicable native host. Use optimized C (start with
`clang -O2` and record all flags), AArch64 on both ARM64 hosts and x86-64
on Linux x64. Use the same caller, outputs, input distribution, safety and
lifetime obligations, allocation strategy and thread budget. Explain every
necessary difference. Check that the work survived optimization. A C
caller, compiler listing or comparison with the Dart SDK cannot replace
either control.

Build the controls in scratch space. Publish the sources, commands, target,
CPU, toolchain, input, output oracle and measurements in the issue, PR or
linked benchmark notes. Keep these sources out of the compiler and runtime.
Use [the reference runner](../../../bench/README.md#native-references).
Include both a complete program and its hot work. Separate setup, startup,
allocation, collection and synchronization costs where they matter. Try
small inputs as well as sustained work and a counterexample to the fast
path. For #392 compare `--parallel=0`, `--parallel=auto` and the relevant
explicit policy, prove overlap where legal and check required serial order.
A Dart isolate or a compiler process cannot stand in for a native worker.

## 2. Hot functions

Build again with `--symbols`, profile on inputs that represent the workload, and keep the few functions that take most of the time. Read each one's instructions next to its LIR, looking for:

- values reloaded or spilled that could stay in registers;
- checks repeated on a path that already made them;
- branches and calls that do not depend on the function's inputs.

## 3. Candidate

Optimize one emitted function at a time against its current machine code.
Keep calls, arguments, order and observable memory effects under the
target ABI. Add no indirect jump. A local sequential proof applies only
within its ownership boundary. For shared work also prove independence,
synchronization and result ordering.

A candidate may be timed in a copy of the executable, as long as nothing else in it changes. Drop it unless it beats the baseline under the rule in step 7, without growing the text.

## 4. Equivalence

State the contract first. Preserve termination, results in the actual ABI
locations, preserved registers, stack, visible memory, calls and observable
failures for every admitted input. Include floating-point bits and
indirect results where used. Check the platform ABI for macOS ARM64,
Linux ARM64 and System V AMD64 on Linux x64. Never reuse one target's
register list as the specification of another.

Prove the rule in `formal/lean`. Model the required instructions in
`formal/lean/dartc/aarch64` or `formal/lean/dartc/x86_64`. A shared MIR
proof can cover multiple consumers. Check each concrete encoding that
the result depends on. Drop a candidate whose equivalence cannot be shown.

## 5. Rule

Find the fact that made the candidate valid, and the stage of `pub/` that already knows it:

- a MIR rewrite in `dartc_optimize`;
- lowering in `dartc_lowering`, allocation in `dartc_isa` or emission in `dartc_aarch64` and `dartc_x86_64`.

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

Meet or beat optimized C per workload and target. Compare text against both
references and remove avoidable excess. Speed work may not grow program
bytes. Recheck noisy results with longer runs. Missing data, an inconclusive
speed claim and a reproducible loss stay open. Never offset a loss with a
win on another workload or host. Report both the program and its controls.

- the file and text bytes;
- the time with its spread, and peak RSS;
- the cases that got slower;
- the references' bytes and time beside dartc's.

Report `tool/build.dart` time and bytes before and after separately. Include
the reference `dartc-benchmark` blocks for the PR head per host, alongside
the revision comparison. For a change that leaves generated code unaffected,
build the same input with both revisions and hash each artifact. Record the
target, options and both digests. An identical output cannot demonstrate a
new capability. See the [list measurements](../../../bench/lists.md#native-measurements)
for an example of reporting a correct result that missed C speed on all hosts.
`--conformance` lists co19 outcome changes between revisions.

## Before pushing

Review has found these in generated programs; check them first.

- An algorithm without a proof bound through `tool/formal.dart`. Use the formal binding skill.
- A stress option that misses a case: `collectsAlways` must collect before the first allocation too, and after any state a region or a collection restores.
- An immediate at the edge of its field: a signed offset that equals the field's bound, a frame offset folded past it.
- A relocation that loses a carry: a page offset that one ADRP shares between accesses must stay within its page.
- A rewrite that one frame runs for every iteration while storage in that frame is still read.
- A store that a later store overwrites, and a block left without predecessors after a rewrite.
- A claim about bytes or time measured with a compiler that was not built from the commit.
