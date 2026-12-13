---
name: dartc-formal-binding
description: Use when a change in pub/ adds or changes an algorithm that formal/lean must prove, such as an optimizer rewrite, an analysis that lowering trusts, or an encoding. Prove a checker sound in Lean and bind it to what the code produces through tool/formal.dart.
---

A proof binds code only when `dart run tool/formal.dart` makes Lean check what the code produces. A comment that names a proof binds nothing. Review asks for this for every new algorithm, so prove it before pushing.

## 1. Model

Model only what the algorithm's claim needs, in `formal/lean/dartc/<package>/`.

Start from the pinned language, public library or ABI contract and the actual
SSA inputs. Legacy layouts, VM behavior and test outputs cannot supply proof
assumptions. Prove a shared rule once. Bind it to every consumer whose
encoding or ABI the proof depends on. Cover Linux ARM64 as well as Darwin
for shared AArch64 code, and bind Linux x64 to its own emitted instructions.
See [native acceptance](../../../ARCHITECTURE.md#native-acceptance).

- Reuse `optimize/mir.lean` for blocks, transfers and environments, `optimize/blocks.lean` for lemmas about them, and `optimize/heap.lean` for objects. Write a model of your own only when the claim needs values those do not have, as `optimize/regions.lean` does to tell references from scalars.
- Leave operations abstract: a relation from an environment and a state to a value and a state. Assume only what the claim needs, and name each assumption in the theorem, as `Local`, `Objects` and `Arithmetic` do.
- Make what MIR's types guarantee part of the semantics, so that a run that breaks them does not exist. Do not add it as a hypothesis on every theorem.
- Write down what the proof stops at, such as the allocator's contract with lowering, in `formal/README.md`.

## 2. Checker and theorem

Write a checker in `Bool` that Lean's kernel can decide, and prove that what it accepts satisfies the claim.

- Check exactly the facts the proof uses, as decidable conditions. Checking that the facts hold is easier to prove than deriving them from a property such as SSA form.
- Also check what the verifier and the target need even when the proof does not: values defined once (`defined` in `blocks.lean`), objects with the fields that are written, flags such as `reference` that lowering reads.
- When the proof fails, find out whether the code is wrong before strengthening the checker. The read-order condition in `constructions.lean` and the frame-storage refusal in both loop passes were real bugs that the proof found.

## 3. Binding

Add a part of `tool/formal.dart`, as `formal_loops.dart` and `formal_regions.dart` do.

- Generate inputs from a fixed seed, run the `pub/` code on them, and write one `example : checker … = true := by decide +kernel` for each output.
- Encode MIR with `_leanBlocks`, giving only the operations' encoding. Encode every distinction the checker relies on. A reference store is `write` and a scalar store is not, so a link written without its barrier is refused.
- Call `_rewrote` with the number of outputs, so that a pass that finds nothing fails instead of checking an empty file.
- Make the `pub/` entry points public in the package that owns them. Move an analysis to the package whose code trusts it rather than reaching into a private one.
- Break the code on purpose once for each condition the checker adds, and see Lean refuse. Restore it.
- Add a row to the table in `formal/README.md` and a section that says what is proved and what is assumed.

## Lean

`tool/setup.dart` pins Lean 4.34.1 with its standard library only, and warnings are errors.

- There is no Mathlib: no `tauto`, `by_contra`, `convert` or `set`. Use `rcases`, `cases h : e`, `rw` and `simp only`.
- A `simp` argument that is not used and a deprecated name such as `if_pos` fail the build. Use `↓reduceIte`.
- An `@` pattern in `induction` or `cases` binds a constructor's implicit arguments in the order Lean gives them, not the order they are written. Print it with `#check @Run.call` in a scratch file first.
- A name defined in the namespace, such as `defined`, hides an automatic implicit argument of the same name in a later theorem.
- Give a type to a bound variable that only indexes a list, as in `∀ (j : Nat), xs[j]? = …`.
- Check one statement with `lake env lean <file>` on a scratch file, without building everything.
