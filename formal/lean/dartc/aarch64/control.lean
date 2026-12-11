/-
`FunctionEmitter` in pub/dartc_aarch64/lib/src/emitter.dart lays out a function's
blocks, fuses comparisons into the branches that test them, keeps the flags across
comparisons of the same operands, inverts a branch whose taken edge alone moves values,
threads branches through empty blocks and shares one epilogue among returns.
`block_sound` proves that the code `accepts` admits for a block, started where the
block's code starts in the state the checker gives its entry, ends where the block's
successor starts, in that successor's state, or restores the frame and returns.
`dart run tool/formal.dart` makes Lean check `accepts` on what the emitter writes.
-/
import Std

namespace control

abbrev Word := BitVec 64

/-! ## The machine -/

structure Flags where
  n : Bool
  z : Bool
  c : Bool
  v : Bool
  deriving DecidableEq, Repr

/-- NZCV of `x + y`, as AddWithCarry with no carry in sets them. -/
def addFlags (x y : Word) : Flags :=
  ⟨(x + y).msb, x + y == 0, decide (2 ^ 64 ≤ x.toNat + y.toNat),
    x.msb == y.msb && (x + y).msb != x.msb⟩

/-- NZCV of `x - y`, as AddWithCarry of `x`, `NOT y` and a carry in sets them. -/
def subFlags (x y : Word) : Flags :=
  ⟨(x - y).msb, x - y == 0, decide (y.toNat ≤ x.toNat),
    x.msb != y.msb && (x - y).msb != x.msb⟩

/-- Whether condition `c` holds, as the Arm architecture's ConditionHolds defines it. -/
def condHolds (c : Nat) (f : Flags) : Bool :=
  let r := match c / 2 with
    | 0 => f.z
    | 1 => f.c
    | 2 => f.n
    | 3 => f.v
    | 4 => f.c && !f.z
    | 5 => f.n == f.v
    | 6 => f.n == f.v && !f.z
    | _ => true
  if c % 2 = 1 ∧ c ≠ 15 then !r else r

/-- The instructions the model decodes. Registers are numbered as in the encoding.
Where register 31 is the stack pointer, it is `regs 31`; where it is the zero register,
reads give zero and writes are dropped. -/
inductive Instr where
  /-- B to a word, or to a symbol at a call site. -/
  | b (target : Int)
  /-- BL, whose target is a symbol. -/
  | bl
  | bcond (c : Nat) (target : Int)
  /-- CBZ, or CBNZ where `nonzero`. -/
  | cbz (nonzero : Bool) (t : Nat) (target : Int)
  | blr (n : Nat)
  | ret
  /-- ADD, SUB, ADDS or SUBS (immediate). Register 31 is SP, except as the
  destination of ADDS and SUBS, where it is XZR. -/
  | addImm (setFlags sub : Bool) (d n : Nat) (imm : Word)
  /-- SUBS (shifted register) without a shift; CMP where `d` is 31. -/
  | subsReg (d n m : Nat)
  /-- ADDS (shifted register) without a shift, to a register. -/
  | addsReg (d n m : Nat)
  /-- MOV (register): ORR from XZR. -/
  | movReg (d m : Nat)
  /-- MOVN, MOVZ or MOVK: `keep` keeps the other bits, `invert` inverts the result. -/
  | movWide (invert keep : Bool) (d : Nat) (imm : Nat) (shift : Nat)
  /-- LDR or STR of a word at `n` plus `offset`, which may move `n` before or after. -/
  | single (load : Bool) (writeback : Nat) (t n : Nat) (offset : Word)
  /-- LDP or STP of two words. `writeback` is 0 for none, 1 for after and 2 for
  before. -/
  | pair (load : Bool) (writeback : Nat) (t1 t2 n : Nat) (offset : Word)
  /-- An instruction that changes register `d`, or nothing where it is 31, and
  nothing else: no flags, memory, stack pointer or control. -/
  | other (d : Nat)
  /-- Anything else, which the model does not run. -/
  | unknown
  deriving DecidableEq, Repr

/-- The `n` bits of `w` from bit `low`. -/
def bits (w low n : Nat) : Nat := w / 2 ^ low % 2 ^ n

/-- The `n`-bit field `x` as a signed integer. -/
def signed (x n : Nat) : Int := if x < 2 ^ (n - 1) then x else (x : Int) - 2 ^ n

/-- What the A64 word `w` at word `at` is, as the Arm architecture encodes it. -/
def decode (at_ w : Nat) : Instr :=
  let d := bits w 0 5
  let n := bits w 5 5
  let m := bits w 16 5
  let target (low count : Nat) : Int := at_ + signed (bits w low count) count
  if bits w 26 6 = 0b000101 then .b (target 0 26)
  else if bits w 26 6 = 0b100101 then .bl
  else if bits w 24 8 = 0x54 ∧ bits w 4 1 = 0 then .bcond (bits w 0 4) (target 5 19)
  else if bits w 24 8 = 0xB4 then .cbz false d (target 5 19)
  else if bits w 24 8 = 0xB5 then .cbz true d (target 5 19)
  else if w = 0xD65F03C0 then .ret
  else if w - n * 32 = 0xD63F0000 then .blr n
  else
  let imm : Word := BitVec.ofNat 64 (bits w 10 12 * 4096 ^ bits w 22 1)
  match bits w 23 9 with
  | 0x122 => .addImm false false d n imm
  | 0x1A2 => .addImm false true d n imm
  | 0x162 => .addImm true false d n imm
  | 0x1E2 => .addImm true true d n imm
  | 0x1A5 => if d = 31 then .unknown else .movWide false false d (bits w 5 16) (16 * bits w 21 2)
  | 0x125 => if d = 31 then .unknown else .movWide true false d (bits w 5 16) (16 * bits w 21 2)
  | 0x1E5 => if d = 31 then .unknown else .movWide false true d (bits w 5 16) (16 * bits w 21 2)
  | 0x1A6 | 0x126 => .other d
  | _ =>
  match bits w 21 11 with
  | 0x758 => if bits w 10 6 = 0 then .subsReg d n m else .unknown
  | 0x558 => if bits w 10 6 = 0 ∧ d ≠ 31 then .addsReg d n m else .unknown
  | 0x550 => if n = 31 ∧ bits w 10 6 = 0 then .movReg d m else .other d
  | 0x458 | 0x658 | 0x4D8 | 0x150 => .other d
  | 0x4D4 => if bits w 11 1 = 0 then .other d else .unknown
  | 0x4D6 => if bits w 10 6 = 2 then .other d else .unknown
  | 0x7C0 | 0x7C2 =>
    if bits w 10 2 = 1 ∨ bits w 10 2 = 3 then
      if d = n ∨ d = 31 ∨ bits w 12 9 % 8 ≠ 0 then .unknown
      else .single (bits w 22 1 = 1) (if bits w 10 2 = 1 then 1 else 2) d n
        (BitVec.ofInt 64 (signed (bits w 12 9) 9))
    else .unknown
  | _ =>
  match bits w 22 10 with
  | 0x3E5 => if d = 31 then .unknown else .single true 0 d n (BitVec.ofNat 64 (8 * bits w 10 12))
  | 0x3E4 => .single false 0 d n (BitVec.ofNat 64 (8 * bits w 10 12))
  | _ =>
  if bits w 26 6 = 0b101010 ∧ 1 ≤ bits w 23 3 ∧ bits w 23 3 ≤ 3 then
    let load := bits w 22 1 = 1
    let t2 := bits w 10 5
    let mode := bits w 23 3
    let writeback := if mode = 1 then 1 else if mode = 3 then 2 else 0
    if load ∧ (d = t2 ∨ d = 31 ∨ t2 = 31 ∨ writeback ≠ 0 ∧ (d = n ∨ t2 = n)) then .unknown
    else if ¬load ∧ writeback ≠ 0 ∧ (d = n ∨ t2 = n) ∧ n ≠ 31 then .unknown
    else .pair load writeback d t2 n (BitVec.ofInt 64 (8 * signed (bits w 15 7) 7))
  else if w = 0xD503201F then .other 31
  else .unknown

structure State where
  regs : Nat → Word
  mem : Word → Word
  flags : Flags
  pc : Nat

def upd (f : α → β) [DecidableEq α] (a : α) (x : β) : α → β := fun b => if b = a then x else f b

/-- Register `r` where 31 is the zero register. -/
def State.zr (σ : State) (r : Nat) : Word := if r = 31 then 0 else σ.regs r

def State.setReg (σ : State) (r : Nat) (x : Word) : State := {σ with regs := upd σ.regs r x}

/-- Writes `x` to `r` unless 31 is the zero register there. -/
def State.setZr (σ : State) (r : Nat) (x : Word) : State := if r = 31 then σ else σ.setReg r x

def State.store (σ : State) (a x : Word) : State := {σ with mem := upd σ.mem a x}

/-- What a word MOVZ, MOVN or MOVK writes. -/
def wide (invert keep : Bool) (old : Word) (imm shift : Nat) : Word :=
  let part := BitVec.ofNat 64 imm <<< shift
  if keep then (old &&& ~~~(BitVec.ofNat 64 0xFFFF <<< shift)) ||| part
  else if invert then ~~~part else part

/-- What an instruction that writes no control does, apart from moving to the next
word. Calls and `other` are not functions of the state and have no `exec`. -/
def exec (σ : State) : Instr → Option State
  | .addImm setFlags sub d n imm =>
    let x := σ.regs n
    let r := if sub then x - imm else x + imm
    if setFlags then
      some ({σ with flags := if sub then subFlags x imm else addFlags x imm}.setZr d r)
    else some (σ.setReg d r)
  | .subsReg d n m => some ({σ with flags := subFlags (σ.zr n) (σ.zr m)}.setZr d (σ.zr n - σ.zr m))
  | .addsReg d n m =>
    some ({σ with flags := addFlags (σ.zr n) (σ.zr m)}.setZr d (σ.zr n + σ.zr m))
  | .movReg d m => some (σ.setZr d (σ.zr m))
  | .movWide invert keep d imm shift => some (σ.setReg d (wide invert keep (σ.regs d) imm shift))
  | .single load writeback t n offset =>
    let base := σ.regs n
    let a := if writeback = 1 then base else base + offset
    let σ1 := if load then σ.setReg t (σ.mem a) else σ.store a (σ.zr t)
    some (if writeback = 0 then σ1 else σ1.setReg n (base + offset))
  | .pair load writeback t1 t2 n offset =>
    let base := σ.regs n
    let a := if writeback = 1 then base else base + offset
    let σ1 := if load then (σ.setReg t1 (σ.mem a)).setReg t2 (σ.mem (a + 8))
      else (σ.store a (σ.zr t1)).store (a + 8) (σ.zr t2)
    some (if writeback = 0 then σ1 else σ1.setReg n (base + offset))
  | _ => none

/-- The registers a call may change: x0 to x18 and x30. -/
def clobbered : List Nat := List.range 19 ++ [30]

/-- A call keeps the registers the procedure call standard has a callee keep, x19 to
x29 and SP, and the words of its caller's frame that `keep` names by their offset from
SP: those the caller lends no callee. Registers past 31 do not exist, and no code reads
them. -/
def Called (keep : Word → Bool) (σ σ' : State) : Prop :=
  (∀ r, r ∉ clobbered → σ'.regs r = σ.regs r) ∧
  (∀ a, keep (a - σ.regs 31) → σ'.mem a = σ.mem a) ∧
  σ'.pc = σ.pc + 1

/-- A function's code, decoded, the words at which it calls a symbol, and the words of
its frame a call keeps. -/
structure Prog where
  code : List Instr
  calls : List Nat
  keep : Word → Bool

def Prog.fetch (P : Prog) (pc : Nat) : Instr := P.code[pc]?.getD .unknown

def jumpTo (σ : State) (t : Int) : State := {σ with pc := t.toNat}

/-- One step of the machine. A return, and a branch at a call site, leave the function
and have no step here. -/
inductive Step (P : Prog) : State → State → Prop
  | exact : exec σ (P.fetch σ.pc) = some σ' → Step P σ {σ' with pc := σ.pc + 1}
  | other : P.fetch σ.pc = .other d → (∀ r, r ≠ d ∨ r = 31 → σ'.regs r = σ.regs r) →
      σ'.mem = σ.mem → σ'.flags = σ.flags → σ'.pc = σ.pc + 1 → Step P σ σ'
  | call : P.fetch σ.pc = .bl ∧ σ.pc ∈ P.calls ∨ (∃ n, P.fetch σ.pc = .blr n) →
      Called P.keep σ σ' → Step P σ σ'
  | b : P.fetch σ.pc = .b t → σ.pc ∉ P.calls → 0 ≤ t → Step P σ (jumpTo σ t)
  | bcond : P.fetch σ.pc = .bcond c t → 0 ≤ t →
      Step P σ (if condHolds c σ.flags then jumpTo σ t else {σ with pc := σ.pc + 1})
  | cbz : P.fetch σ.pc = .cbz nonzero r t → 0 ≤ t →
      Step P σ (if (σ.zr r ≠ 0) = nonzero then jumpTo σ t else {σ with pc := σ.pc + 1})

/-- Every run from a state reaches `goal`, while every state it passes satisfies `ok`.
A state that does not satisfy `ok` ends what is claimed. -/
inductive Reaches (P : Prog) (ok goal : State → Prop) : State → Prop
  | goal : goal σ → Reaches P ok goal σ
  | step : (ok σ → ∃ σ', Step P σ σ') → (ok σ → ∀ σ', Step P σ σ' → Reaches P ok goal σ') →
      Reaches P ok goal σ

/-! ## Symbolic states -/

/-- A register, or the word at an offset from SP at the function's entry. -/
inductive Place where
  | reg (r : Nat)
  | cell (offset : Word)
  deriving DecidableEq, Repr

/-- A word: a constant, an entry register plus a constant, or what a place holds now
plus a constant. -/
inductive Term where
  | lit (k : Word)
  | init (r : Nat) (k : Word)
  | at (p : Place) (k : Word)
  deriving DecidableEq, Repr

def valueAt (σ0 σ : State) : Place → Word
  | .reg r => σ.regs r
  | .cell o => σ.mem (σ0.regs 31 + o)

def Term.eval (σ0 σ : State) : Term → Word
  | .lit k => k
  | .init r k => σ0.regs r + k
  | .at p k => valueAt σ0 σ p + k

def Term.plus : Term → Word → Term
  | .lit k, c => .lit (k + c)
  | .init r k, c => .init r (k + c)
  | .at p k, c => .at p (k + c)

/-- Whether `t` reads what `p` holds now. -/
def Term.reads (p : Place) : Term → Bool
  | .at q _ => q == p
  | _ => false

/-- Whether `t` reads a word of memory. -/
def Term.readsCell : Term → Bool
  | .at (.cell _) _ => true
  | _ => false

/-- The flags: those of a subtraction, or N and Z of a result. -/
inductive FlagTerm where
  | sub (a b : Term)
  | result (t : Term)
  deriving DecidableEq, Repr

def FlagTerm.holds (σ0 σ : State) : FlagTerm → Prop
  | .sub a b => σ.flags = subFlags (a.eval σ0 σ) (b.eval σ0 σ)
  | .result t => σ.flags.n = (t.eval σ0 σ).msb ∧ σ.flags.z = (t.eval σ0 σ == 0)

def FlagTerm.reads (p : Place) : FlagTerm → Bool
  | .sub a b => a.reads p || b.reads p
  | .result t => t.reads p

def FlagTerm.readsCell : FlagTerm → Bool
  | .sub a b => a.readsCell || b.readsCell
  | .result t => t.readsCell

/-- What the checker knows: terms for some places, and the flags. -/
structure Sym where
  get : Place → Option Term
  flags : Option FlagTerm

def Agree (σ0 σ : State) (S : Sym) : Prop :=
  (∀ p t, S.get p = some t → t.eval σ0 σ = valueAt σ0 σ p) ∧
  (∀ f, S.flags = some f → f.holds σ0 σ)

/-- The term of what `p` holds now. -/
def Sym.term (S : Sym) (p : Place) : Term := (S.get p).getD (.at p 0)

/-- The term of register `r` where 31 is the zero register. -/
def Sym.zr (S : Sym) (r : Nat) : Term := if r = 31 then .lit 0 else S.term (.reg r)

/-- A register other than `p` whose term is what `p` holds plus a constant. -/
def Sym.witness (S : Sym) (p : Place) : Option (Nat × Word) :=
  (List.range 32).findSome? fun r =>
    if Place.reg r = p then none
    else match S.get (.reg r) with
      | some (.at q k) => if q = p then some (r, k) else none
      | _ => none

/-- `t` in terms of the witness instead of `p`, or nothing where it reads `p` and
there is no witness. -/
def Term.rebase (p : Place) (w : Option (Nat × Word)) : Term → Option Term
  | .at q k => if q = p then w.map fun (r, k0) => .at (.reg r) (k - k0) else some (.at q k)
  | t => some t

def FlagTerm.rebase (p : Place) (w : Option (Nat × Word)) : FlagTerm → Option FlagTerm
  | .sub a b => (a.rebase p w).bind fun a => (b.rebase p w).map fun b => .sub a b
  | .result t => (t.rebase p w).map .result

/-- Forgets what `p` holds, saying what was said in terms of it in terms of a register
that holds it plus a constant, where there is one. -/
def Sym.havoc (S : Sym) (p : Place) : Sym :=
  let w := S.witness p
  { get := fun q => if q = p ∨ (w.map fun (r, _) => Place.reg r) = some q then none
      else (S.get q).bind (Term.rebase p w)
    flags := S.flags.bind (FlagTerm.rebase p w) }

/-- `p` now holds `u`, a term of the state before. -/
def Sym.assign (S : Sym) (p : Place) (u : Term) : Sym :=
  let H := S.havoc p
  match u.rebase p (S.witness p) with
  | some u' => { H with get := fun q => if q = p then some u' else H.get q }
  | none => H

/-- Forgets every word of memory and everything said in terms of them. -/
def Sym.havocCells (S : Sym) : Sym where
  get q := match q with
    | .cell _ => none
    | .reg _ => (S.get q).filter (fun t => !t.readsCell)
  flags := S.flags.filter (fun f => !f.readsCell)

/-- Where `n` plus `offset` is, when the checker knows `n` from SP at the entry and
the address is a multiple of eight from it. -/
def Sym.cellOf (S : Sym) (n : Nat) (offset : Word) : Option Word :=
  match S.get (.reg n) with
  | some (.init 31 k) => if (k + offset) % 8 = 0 then some (k + offset) else none
  | _ => none

/-- Loads the word at `a` into `t`. -/
def Sym.load (S : Sym) (t : Nat) (a : Option Word) : Sym :=
  match a with
  | some o => S.assign (.reg t) (S.term (.cell o))
  | none => S.havoc (.reg t)

def Sym.storeAt (S : Sym) (a : Option Word) (u : Term) : Sym :=
  match a with
  | some o => S.assign (.cell o) u
  | none => S.havocCells

/-- Whether a call keeps the word at `o`: `keep` names it by its offset from SP. -/
def Sym.kept (S : Sym) (keep : Word → Bool) (o : Word) : Bool :=
  match S.get (.reg 31) with
  | some (.init 31 k) => keep (o - k)
  | _ => false

/-- Whether a call may change what `t` reads. -/
def Sym.gone (S : Sym) (keep : Word → Bool) : Term → Bool
  | .at (.reg r) _ => r ∈ clobbered
  | .at (.cell o) _ => !S.kept keep o
  | _ => false

/-- What a call keeps: the registers from x19 to x29, SP and the words of the caller's
frame `keep` names. -/
def Sym.call (S : Sym) (keep : Word → Bool) : Sym :=
  { get := fun q => match q with
      | .reg r => if r ∈ clobbered then none else (S.get q).filter (fun t => !S.gone keep t)
      | .cell o => if S.kept keep o then (S.get q).filter (fun t => !S.gone keep t) else none
    flags := none }

/-- What the checker knows after an instruction that writes no control, or nothing
where it cannot follow it. -/
def Sym.step (S : Sym) : Instr → Option Sym
  | .addImm setFlags sub d n imm =>
    let x := S.term (.reg n)
    let r := x.plus (if sub then -imm else imm)
    if setFlags then
      if d = 31 then
        some {S with flags := some (if sub then .sub x (.lit imm) else .result r)}
      else
        let S1 := S.assign (.reg d) r
        some {S1 with flags := some (.result (S1.term (.reg d)))}
    else some (S.assign (.reg d) r)
  | .subsReg d n m =>
    if d = 31 then some {S with flags := some (.sub (S.zr n) (S.zr m))}
    else some {S.havoc (.reg d) with flags := none}
  | .addsReg d _ _ =>
    if d = 31 then none else
    let S1 := S.havoc (.reg d)
    some {S1 with flags := some (.result (.at (.reg d) 0))}
  | .movReg d m => some (if d = 31 then S else S.assign (.reg d) (S.zr m))
  | .movWide invert keep d imm shift =>
    some (match S.term (.reg d), keep with
      | .lit old, _ => S.assign (.reg d) (.lit (wide invert keep old imm shift))
      | _, false => S.assign (.reg d) (.lit (wide invert keep 0 imm shift))
      | _, true => S.havoc (.reg d))
  | .single load writeback t n offset =>
    if load ∧ writeback ≠ 0 ∧ t = n then none else
    let a := S.cellOf n (if writeback = 1 then 0 else offset)
    let S1 := if load then S.load t a else S.storeAt a (S.zr t)
    some (if writeback = 0 then S1 else S1.assign (.reg n) ((S1.term (.reg n)).plus offset))
  | .pair load writeback t1 t2 n offset =>
    if load ∧ writeback ≠ 0 ∧ (t1 = n ∨ t2 = n) then none else
    let a := S.cellOf n (if writeback = 1 then 0 else offset)
    let S1 := if load then (S.load t1 a).load t2 (a.map (· + 8))
      else let S0 := S.storeAt a (S.zr t1); S0.storeAt (a.map (· + 8)) (S0.zr t2)
    some (if writeback = 0 then S1 else S1.assign (.reg n) ((S1.term (.reg n)).plus offset))
  | .other d => some (if d = 31 then S else S.havoc (.reg d))
  | _ => none

/-! ## The function and its checker -/

/-- What a LIR definition is, as far as control flow goes. -/
inductive Op where
  | const
  | less (x y : Nat)
  | equal (x y : Nat)
  /-- A direct call; `tail` where its block returns its result at once. -/
  | call (tail : Bool)
  | other
  deriving DecidableEq, Repr

structure Edge where
  target : Nat
  args : List Nat
  deriving DecidableEq, Repr

inductive End where
  | ret (v : Nat)
  | jump (e : Edge)
  | branch (c : Nat) (yes no : Edge)
  deriving DecidableEq, Repr

structure Block where
  params : List Nat
  defs : List (Nat × Op)
  last : End
  deriving DecidableEq, Repr

/-- Where the allocator keeps a value: a register, or a word at a byte offset from SP
once the frame is built. -/
inductive Loc where
  | reg (r : Nat)
  | slot (bytes : Nat)
  deriving DecidableEq, Repr

/-- A LIR function, by value numbers, and what the emitter wrote for it: the words,
the words that call a symbol, where each block starts, the block that returns before
the frame is built, the constants, the registers the entry's parameters arrive in,
where the allocator keeps each value, and the frame's layout. -/
structure Fn where
  blocks : List Block
  code : List Nat
  calls : List Nat
  starts : List Nat
  exit : Option Nat
  consts : List (Nat × Word)
  args : List (Nat × Nat)
  locs : List (Nat × Loc)
  saved : Nat
  link : Nat
  deriving Repr

/-- The words of the frame a call keeps, by their offset from the frame's base, where
the checker requires SP at a call: the saved registers and spill slots, the `saved`
bytes from the base, and the frame record at `link`. The buffers between, which the
function lends its callees, a call may change. -/
def Fn.keep (f : Fn) (o : Word) : Bool :=
  o.toNat < f.saved || f.link ≤ o.toNat && o.toNat < f.link + 16

def Fn.prog (f : Fn) : Prog := ⟨f.code.mapIdx decode, f.calls, f.keep⟩

def Fn.block (f : Fn) (b : Nat) : Block := f.blocks.getD b ⟨[], [], .ret 0⟩

def Fn.start (f : Fn) (b : Nat) : Nat := f.starts.getD b 0

/-- Where the words of block `b` end: where the next block's start, or the code's end. -/
def Fn.limit (f : Fn) (b : Nat) : Nat :=
  f.starts.foldl (fun l s => if f.start b < s ∧ s < l then s else l) f.code.length

/-- Whether an edge into a block moves no value: each parameter is unallocated or
where its argument is. -/
def Fn.still (f : Fn) (e : Edge) : Bool :=
  ((f.block e.target).params.zip e.args).all fun (p, a) =>
    match (List.lookup p f.locs) with
    | none => true
    | some l => (List.lookup a f.locs) == some l

/-- The blocks a branch to `t` may reach instead: `t`, and through each block other
than the entry that only jumps on without moving a value, the block it reaches. -/
def Fn.onward (f : Fn) : Nat → Nat → List Nat
  | 0, t => [t]
  | n + 1, t => t :: match f.block t with
    | ⟨_, [], .jump e⟩ => if t ≠ 0 ∧ f.still e then f.onward n e.target else []
    | _ => []

def Fn.reach (f : Fn) (t : Nat) : List Nat := f.onward f.blocks.length t

/-- What the checker knows at the start of each block: every register at the entry,
the registers a return restores at the block that returns before the frame is built,
and `frame` at any other. -/
def Fn.spec (f : Fn) (frame : List (Place × Term)) (b : Nat) : List (Place × Term) :=
  if b = 0 then (List.range 32).map fun r => (.reg r, .init r 0)
  else if f.exit = some b then (List.range 13).map fun i => (.reg (19 + i), .init (19 + i) 0)
  else frame

def Sym.ofSpec (spec : List (Place × Term)) : Sym := ⟨(fun x => List.lookup x spec), none⟩

def Sym.meets (S : Sym) (spec : List (Place × Term)) : Bool :=
  spec.all fun (p, t) => S.get p == some t

/-- Whether x19 to x30 and SP hold what they held at the entry. -/
def Sym.restored (S : Sym) : Bool :=
  (List.range 13).all fun i => S.get (.reg (19 + i)) == some (.init (19 + i) 0)

/-- A relation a branch tests: `a = b`, or `a < b` as signed words. -/
inductive Rel where
  | eq (a b : Term)
  | lt (a b : Term)
  deriving DecidableEq, Repr

def Rel.holds (σ0 σ : State) : Rel → Bool
  | .eq a b => a.eval σ0 σ == b.eval σ0 σ
  | .lt a b => (a.eval σ0 σ).slt (b.eval σ0 σ)

/-- The relation the condition `c` tests on the flags, and whether it holds where `c`
holds. -/
def tested (flags : Option FlagTerm) (c : Nat) : Option (Rel × Bool) :=
  match flags, c with
  | some (.sub a b), 0 => some (.eq a b, true)
  | some (.sub a b), 1 => some (.eq a b, false)
  | some (.sub a b), 11 => some (.lt a b, true)
  | some (.sub a b), 10 => some (.lt a b, false)
  | some (.sub a b), 12 => some (.lt b a, true)
  | some (.sub a b), 13 => some (.lt b a, false)
  | some (.result t), 0 => some (.eq t (.lit 0), true)
  | some (.result t), 1 => some (.eq t (.lit 0), false)
  | some (.result t), 4 => some (.lt t (.lit 0), true)
  | some (.result t), 5 => some (.lt t (.lit 0), false)
  | _, _ => none

/-- A value's place, where the checker knows SP. -/
def Fn.place (f : Fn) (S : Sym) (v : Nat) : Option Place :=
  match (List.lookup v f.locs), S.get (.reg 31) with
  | some (.reg r), _ => some (.reg r)
  | some (.slot n), some (.init 31 k) => some (.cell (k + BitVec.ofNat 64 n))
  | _, _ => none

/-- A place read at a word, and the value the allocator keeps there. -/
abbrev Read := Nat × Place × Nat

/-- `k` such that `t` is `u` plus `k`, where both add to the same thing. -/
def Term.minus : Term → Term → Option Word
  | .lit a, .lit b => some (a - b)
  | .init r a, .init s b => if r = s then some (a - b) else none
  | .at p a, .at q b => if p = q then some (a - b) else none
  | _, _ => none

/-- `k` such that `t` is value `v` plus `k`, where `v` is a constant or an argument. -/
def Fn.known (f : Fn) (t : Term) (v : Nat) : Option Word :=
  match t with
  | .lit m => (List.lookup v f.consts).map (m - ·)
  | .init r m => if (v, r) ∈ f.args then some m else none
  | .at _ _ => none

/-- `k` such that `t` is what the allocator keeps value `v` in plus `k` at word `q`, and
what that reads. -/
def Fn.held (f : Fn) (S : Sym) (q : Nat) (t : Term) (v : Nat) : Option (Word × List Read) :=
  (f.place S v).bind fun l =>
    ((t.minus (.at l 0)).or (t.minus (S.term l))).map fun k => (k, [(q, l, v)])

/-- `k` such that `t` is value `v` plus `k` at word `q`, and what that reads. -/
def Fn.denote (f : Fn) (S : Sym) (q : Nat) (t : Term) (v : Nat) : Option (Word × List Read) :=
  ((f.known t v).map fun k => (k, [])).or (f.held S q t v)

/-- `k` such that `a` is value `x` plus `k` and `b` is value `y` plus `k`. -/
def Fn.pair (f : Fn) (S : Sym) (q : Nat) (a b : Term) (x y : Nat) : Option (Word × List Read) :=
  match f.denote S q a x, f.denote S q b y with
  | some (k1, r1), some (k2, r2) => if k1 = k2 then some (k1, r1 ++ r2) else none
  | _, _ => none

/-- Whether `rel` holding means that condition `c`, defined in block `b` as a comparison,
holds or that it does not, and what that reads. -/
def Fn.byDef (f : Fn) (b : Nat) (S : Sym) (q c : Nat) : Rel → Option (Bool × List Read)
  | .lt a z =>
    match List.lookup c (f.block b).defs with
    | some (.less x y) => (f.pair S q a z x y).bind fun (k, rs) =>
        if k = 0 then some (true, rs) else none
    | _ => none
  | .eq a z =>
    match List.lookup c (f.block b).defs with
    | some (.equal x y) =>
      ((f.pair S q a z x y).or (f.pair S q a z y x)).map fun (_, rs) => (true, rs)
    | _ => none

/-- Whether `rel` holding means that condition `c` holds or that it does not, where `rel`
tests the condition against zero, and what that reads. -/
def Fn.byZero (f : Fn) (S : Sym) (q c : Nat) : Rel → Option (Bool × List Read)
  | .eq a z =>
    if z = .lit 0 then
      (f.denote S q a c).bind fun (k, rs) => if k = 0 then some (false, rs) else none
    else none
  | .lt _ _ => none

/-- Whether `rel` holding means that block `b`'s branch condition holds or that it does
not, and what that reads. -/
def Fn.means (f : Fn) (b : Nat) (S : Sym) (q : Nat) (rel : Rel) : Option (Bool × List Read) :=
  match (f.block b).last with
  | .branch c _ _ => (f.byDef b S q c rel).or (f.byZero S q c rel)
  | _ => none

/-- What the code has learned of block `b`'s condition once a branch at word `q` that
tests `test` goes the way `taken` says, and what that reads; nothing where it cannot go
that way, as the condition holds as `known` says. -/
def Fn.learn (f : Fn) (b : Nat) (S : Sym) (q : Nat) (test : Option (Rel × Bool)) (taken : Bool)
    (known : Option Bool) : List Read × Option (Option Bool) :=
  match test.bind fun (rel, pos) => (f.means b S q rel).map fun (s, rs) =>
      ((taken == pos) == s, rs) with
  | some (holds, rs) =>
    match known with
    | some h => (rs, if h = holds then some known else none)
    | none => (rs, some (some holds))
  | none => ([], some known)

/-- The blocks block `b` may end at, where its condition holds as `known` says. -/
def Fn.next (f : Fn) (b : Nat) (known : Option Bool) : List Nat :=
  match (f.block b).last, known with
  | .jump e, _ => f.reach e.target
  | .branch _ y _, some true => f.reach y.target
  | .branch _ _ n, some false => f.reach n.target
  | .branch _ y n, none => (f.reach y.target).filter (· ∈ f.reach n.target)
  | .ret _, _ => []

/-- Whether block `b` may leave the function here: it returns, or jumps to a block that
only returns a parameter, and a tail call's block returns that call's result. -/
def Fn.leaves (f : Fn) (b : Nat) (tail : Bool) : Bool :=
  match (f.block b).last with
  | .ret v => match (f.block b).defs.getLast? with
    | some (w, .call true) => tail && w == v
    | _ => !tail
  | .jump e => match f.block e.target with
    | ⟨ps, [], .ret v⟩ => !tail && ps.contains v
    | _ => false
  | _ => false

/-- Whether SP is where `frame` has it, the frame's base, from which `Fn.keep` names the
words a call keeps. -/
def Sym.based (S : Sym) (frame : List (Place × Term)) : Bool :=
  match frame.lookup (.reg 31) with
  | some t => S.get (.reg 31) == some t
  | none => false

/-- Follows block `b`'s code from word `pc`, where the checker knows `S`. `first` holds
at the word the block starts at, and `known` is what the code has tested of the
block's condition. Gives the places the code reads, or nothing where it cannot show
that each way through ends at a block the LIR function goes to, in that block's
state, or returns with the frame restored. -/
def Fn.walk (f : Fn) (frame : List (Place × Term)) (b : Nat) :
    Nat → Sym → Nat → Bool → Option Bool → Option (List Read)
  | 0, _, _, _, _ => none
  | fuel + 1, S, pc, first, known =>
    let moved := (f.next b known).any fun t =>
      f.start t == pc && S.meets (f.spec frame t) && (!first || !(t == b))
    if moved then some [] else
    -- Outside its own words, a block only runs the shared restore of the frame.
    let own := f.start b ≤ pc && pc < f.limit b
    let go (S' : Sym) (pc' : Nat) (known' : Option Bool) := f.walk frame b fuel S' pc' false known'
    let branches := match f.prog.fetch pc with
      | .b _ | .bcond _ _ | .cbz _ _ _ | .bl | .blr _ => true
      | _ => false
    if branches && !own then none else
    match f.prog.fetch pc with
    | .b t =>
      if pc ∈ f.calls then
        if f.leaves b true && S.restored then some [] else none
      else if 0 ≤ t then go S t.toNat known else none
    | .ret => if f.leaves b false && S.restored then some [] else none
    | .bcond c t =>
      if t < 0 then none else
      let test := tested S.flags c
      let way (taken : Bool) (pc' : Nat) : Option (List Read) :=
        match f.learn b S pc test taken known with
        | (rs, some known') => (go S pc' known').map (rs ++ ·)
        | (rs, none) => some rs
      match way true t.toNat, way false (pc + 1) with
      | some r1, some r2 => some (r1 ++ r2)
      | _, _ => none
    | .cbz nonzero r t =>
      if t < 0 then none else
      let test := some (Rel.eq (S.zr r) (.lit 0), !nonzero)
      let way (taken : Bool) (pc' : Nat) : Option (List Read) :=
        match f.learn b S pc test taken known with
        | (rs, some known') => (go S pc' known').map (rs ++ ·)
        | (rs, none) => some rs
      match way true t.toNat, way false (pc + 1) with
      | some r1, some r2 => some (r1 ++ r2)
      | _, _ => none
    | .bl => if pc ∈ f.calls ∧ S.based frame then go (S.call f.keep) (pc + 1) known else none
    | .blr _ => if S.based frame then go (S.call f.keep) (pc + 1) known else none
    | i => match S.step i with
      | some S' => go S' (pc + 1) known
      | none => none

/-- The registers the code writes, the registers a call changes among them. -/
def written (i : Instr) : List Nat :=
  match i with
  | .addImm _ _ d _ _ | .subsReg d _ _ | .addsReg d _ _ | .movReg d _
  | .movWide _ _ d _ _ | .other d => [d]
  | .single load wb t n _ => (if load then [t] else []) ++ (if wb = 0 then [] else [n])
  | .pair load wb t1 t2 n _ => (if load then [t1, t2] else []) ++ (if wb = 0 then [] else [n])
  | .bl | .blr _ => clobbered
  | _ => []

/-- Follows the entry's code until it first leaves straight-line code, and gives what
the checker then knows and the words it stored from SP. -/
def Fn.prologue (f : Fn) : Nat → Sym → Nat → List Word → Sym × List Word
  | 0, S, _, cells => (S, cells)
  | fuel + 1, S, pc, cells =>
    if pc ≠ 0 ∧ f.starts.contains pc then (S, cells) else
    match f.prog.fetch pc with
    | .bcond _ _ | .cbz _ _ _ => f.prologue fuel S (pc + 1) cells
    | .bl => f.prologue fuel (S.call f.keep) (pc + 1) cells
    | i => match S.step i with
      | some S' =>
        let stored := match i with
          | .single false _ _ n o => (S.cellOf n o).toList ++ (S.cellOf n 0).toList
          | .pair false _ _ _ n o =>
            ((S.cellOf n o).toList ++ (S.cellOf n 0).toList).flatMap fun a => [a, a + 8]
          | _ => []
        f.prologue fuel S' (pc + 1) (stored ++ cells)
      | none => (S, cells)

/-- What the checker knows at the start of a block other than the entry and the early
return: SP and x29 as the entry's code leaves them, the registers from x19 to x30 that
no code writes, and the words that hold what those registers held at the entry. Any
other choice would do as well: the checker shows the code keeps it. -/
def Fn.frame (f : Fn) : List (Place × Term) :=
  let (S, cells) := f.prologue f.code.length (Sym.ofSpec (f.spec [] 0)) 0 []
  let writes := (f.code.mapIdx decode).flatMap written
  let regs := [31, 29] ++ ((List.range 12).map (19 + ·)).filter fun r => r ≠ 29 ∧ r ∉ writes
  regs.filterMap (fun r => (S.get (.reg r)).map fun t => (.reg r, t)) ++
  cells.eraseDups.filterMap fun o => match S.get (.cell o) with
    | some (.init r 0) => if 19 ≤ r ∧ r ≤ 30 then some (.cell o, .init r 0) else none
    | _ => none

def Fn.walkBlock (f : Fn) (b : Nat) : Option (List Read) :=
  f.walk f.frame b (2 * f.code.length + 2) (Sym.ofSpec (f.spec f.frame b)) (f.start b) true none

/-- Whether the code of every block is shown to keep the LIR function's control flow. -/
def Fn.accepts (f : Fn) : Bool :=
  f.starts.length = f.blocks.length && f.start 0 = 0 &&
  (List.range f.blocks.length).all fun b => (f.walkBlock b).isSome

/-! ## What a symbolic state says stays true -/

variable {σ0 σ σ' σ1 : State} {S S' : Sym} {p : Place}

/-- `σ'` holds what `σ` holds at every place but `p`. -/
def Same (σ0 σ σ' : State) (p : Place) : Prop := ∀ q, q ≠ p → valueAt σ0 σ' q = valueAt σ0 σ q

theorem Term.eval_plus (σ0 σ : State) (t : Term) (c : Word) :
    (t.plus c).eval σ0 σ = t.eval σ0 σ + c := by
  cases t <;> simp [Term.plus, Term.eval, BitVec.add_assoc]

theorem Term.eval_minus {t u : Term} (h : t.minus u = some k) (σ0 σ : State) :
    t.eval σ0 σ = u.eval σ0 σ + k := by
  cases t <;> cases u <;> simp only [Term.minus, Term.eval] at h ⊢ <;> (try split at h) <;>
    (try simp at h) <;> (try subst_vars) <;> (try (simp at h; subst h)) <;> bv_omega

theorem Term.eval_same {t : Term} (h : t.reads p = false) (same : Same σ0 σ σ' p) :
    t.eval σ0 σ' = t.eval σ0 σ := by
  cases t with
  | «at» q k => simp [Term.reads] at h; simp [Term.eval, same q h]
  | _ => rfl

theorem Sym.term_eval' (hA : ∀ p t, S.get p = some t → t.eval σ0 σ = valueAt σ0 σ p) (p : Place) :
    (S.term p).eval σ0 σ = valueAt σ0 σ p := by
  unfold Sym.term
  cases h : S.get p with
  | none => simp [Term.eval]
  | some t => simpa using hA p t h

theorem Sym.term_eval (hA : Agree σ0 σ S) (p : Place) : (S.term p).eval σ0 σ = valueAt σ0 σ p :=
  Sym.term_eval' hA.1 p

theorem Sym.zr_eval (hA : Agree σ0 σ S) (r : Nat) : (S.zr r).eval σ0 σ = σ.zr r := by
  unfold Sym.zr State.zr
  split
  · rfl
  · exact S.term_eval hA (.reg r)

theorem Sym.witness_some (h : S.witness p = some (r, k0)) :
    Place.reg r ≠ p ∧ S.get (.reg r) = some (.at p k0) := by
  unfold Sym.witness at h
  obtain ⟨x, _, hx⟩ := List.exists_of_findSome?_eq_some h
  split at hx
  · simp at hx
  · split at hx
    · split at hx
      · simp at hx; obtain ⟨rfl, rfl⟩ := hx; subst_vars; simp_all
      · simp at hx
    · simp at hx

/-- What a witness of `p` holds in `σ`. -/
def Witnesses (σ0 σ : State) (p : Place) (w : Option (Nat × Word)) : Prop :=
  ∀ r k0, w = some (r, k0) → Place.reg r ≠ p ∧ valueAt σ0 σ (.reg r) = valueAt σ0 σ p + k0

theorem Sym.witnesses (hA : Agree σ0 σ S) (p : Place) : Witnesses σ0 σ p (S.witness p) := by
  intro r k0 h
  obtain ⟨ne, get⟩ := Sym.witness_some h
  refine ⟨ne, ?_⟩
  have := hA.1 _ _ get
  simp [Term.eval] at this
  exact this.symm

theorem Term.eval_rebase {t t' : Term} (same : Same σ0 σ σ' p) (hw : Witnesses σ0 σ p w)
    (h : t.rebase p w = some t') : t'.eval σ0 σ' = t.eval σ0 σ := by
  cases t with
  | «at» q k =>
    simp only [Term.rebase] at h
    split at h
    · subst_vars
      cases w with
      | none => simp at h
      | some w =>
        obtain ⟨r, k0⟩ := w
        simp at h; subst h
        obtain ⟨ne, hv⟩ := hw r k0 rfl
        simp [Term.eval, same _ ne, hv]; bv_omega
    · simp at h; subst h; simp [Term.eval, same q ‹_›]
  | _ => simp [Term.rebase] at h; subst h; rfl

theorem FlagTerm.holds_rebase {f f' : FlagTerm} (same : Same σ0 σ σ' p)
    (hw : Witnesses σ0 σ p w) (flags : σ'.flags = σ.flags) (h : f.rebase p w = some f')
    (hf : f.holds σ0 σ) : f'.holds σ0 σ' := by
  cases f with
  | sub a b =>
    simp only [FlagTerm.rebase, Option.bind_eq_some_iff, Option.map_eq_some_iff] at h
    obtain ⟨a', ha, b', hb, rfl⟩ := h
    simp [FlagTerm.holds] at hf ⊢
    rw [flags, Term.eval_rebase same hw ha, Term.eval_rebase same hw hb, hf]
  | result t =>
    simp only [FlagTerm.rebase, Option.map_eq_some_iff] at h
    obtain ⟨t', ht, rfl⟩ := h
    simp [FlagTerm.holds] at hf ⊢
    rw [flags, Term.eval_rebase same hw ht]
    exact hf

theorem Sym.havoc_get (hA : Agree σ0 σ S) (same : Same σ0 σ σ' p) :
    ∀ q t, (S.havoc p).get q = some t → t.eval σ0 σ' = valueAt σ0 σ' q := by
  intro q t h
  simp only [Sym.havoc] at h
  split at h
  · simp at h
  · rename_i hq
    simp only [Option.bind_eq_some_iff] at h
    obtain ⟨t0, h0, ht⟩ := h
    have ne : q ≠ p := fun e => hq (.inl e)
    rw [Term.eval_rebase same (S.witnesses hA p) ht, hA.1 q t0 h0, same q ne]

theorem Sym.havoc_flags (hA : Agree σ0 σ S) (same : Same σ0 σ σ' p) (flags : σ'.flags = σ.flags) :
    ∀ f, (S.havoc p).flags = some f → f.holds σ0 σ' := by
  intro f h
  simp only [Sym.havoc, Option.bind_eq_some_iff] at h
  obtain ⟨f0, h0, hf⟩ := h
  exact FlagTerm.holds_rebase same (S.witnesses hA p) flags hf (hA.2 f0 h0)

theorem Sym.havoc_agree (hA : Agree σ0 σ S) (same : Same σ0 σ σ' p) (flags : σ'.flags = σ.flags) :
    Agree σ0 σ' (S.havoc p) :=
  ⟨S.havoc_get hA same, S.havoc_flags hA same flags⟩

theorem Sym.assign_get (hA : Agree σ0 σ S) (same : Same σ0 σ σ' p)
    (now : valueAt σ0 σ' p = u.eval σ0 σ) :
    ∀ q t, (S.assign p u).get q = some t → t.eval σ0 σ' = valueAt σ0 σ' q := by
  intro q t h
  simp only [Sym.assign] at h
  split at h
  · rename_i u' hu
    simp only at h
    split at h
    · subst_vars; simp at h; subst h
      rw [Term.eval_rebase same (S.witnesses hA _) hu, now]
    · exact S.havoc_get hA same q t h
  · exact S.havoc_get hA same q t h

theorem Sym.assign_flags (S : Sym) (p : Place) (u : Term) : (S.assign p u).flags = (S.havoc p).flags := by
  simp only [Sym.assign]; split <;> rfl

theorem Sym.assign_agree (hA : Agree σ0 σ S) (same : Same σ0 σ σ' p)
    (now : valueAt σ0 σ' p = u.eval σ0 σ) (flags : σ'.flags = σ.flags) :
    Agree σ0 σ' (S.assign p u) :=
  ⟨S.assign_get hA same now, by rw [Sym.assign_flags]; exact S.havoc_flags hA same flags⟩

theorem valueAt_flags (q : Place) (F : Flags) : valueAt σ0 {σ with flags := F} q = valueAt σ0 σ q := by
  cases q <;> rfl

theorem valueAt_pc (q : Place) (n : Nat) : valueAt σ0 {σ with pc := n} q = valueAt σ0 σ q := by
  cases q <;> rfl

theorem agree_pc (n : Nat) : Agree σ0 {σ with pc := n} S ↔ Agree σ0 σ S := by
  have e : ∀ t : Term, t.eval σ0 {σ with pc := n} = t.eval σ0 σ := by
    intro t; cases t with
    | «at» q k => simp [Term.eval, valueAt_pc]
    | _ => rfl
  constructor
  · intro ⟨g, f⟩
    refine ⟨fun q t h => by have := g q t h; rwa [e, valueAt_pc] at this, fun x h => ?_⟩
    have := f x h; cases x <;> simpa [FlagTerm.holds, e] using this
  · intro ⟨g, f⟩
    refine ⟨fun q t h => by rw [e, valueAt_pc]; exact g q t h, fun x h => ?_⟩
    have := f x h; cases x <;> simpa [FlagTerm.holds, e] using this

theorem valueAt_setReg_self (r : Nat) (x : Word) : valueAt σ0 (σ.setReg r x) (.reg r) = x := by
  simp [valueAt, State.setReg, upd]

theorem same_setReg (r : Nat) (x : Word) : Same σ0 σ (σ.setReg r x) (.reg r) := by
  intro q ne
  cases q with
  | reg s => simp at ne; simp [valueAt, State.setReg, upd, ne]
  | cell o => rfl

theorem same_flags_setReg (r : Nat) (x : Word) (F : Flags) :
    Same σ0 σ ({σ with flags := F}.setReg r x) (.reg r) := by
  intro q ne; rw [same_setReg r x q ne, valueAt_flags]

theorem same_store (h : a = σ0.regs 31 + o) (x : Word) : Same σ0 σ (σ.store a x) (.cell o) := by
  intro q ne
  cases q with
  | reg s => rfl
  | cell o' =>
    simp at ne
    have : σ0.regs 31 + o' ≠ a := by subst h; intro e; exact ne (by simpa using e)
    simp [valueAt, State.store, upd, this]

theorem valueAt_store_self (h : a = σ0.regs 31 + o) (x : Word) :
    valueAt σ0 (σ.store a x) (.cell o) = x := by
  simp [valueAt, State.store, upd, h]

theorem Sym.cellOf_some (hA : Agree σ0 σ S) (h : S.cellOf n off = some o) :
    σ.regs n + off = σ0.regs 31 + o := by
  unfold Sym.cellOf at h
  split at h
  · rename_i k hk
    split at h
    · simp at h; subst h
      have := hA.1 _ _ hk
      simp [Term.eval, valueAt] at this
      rw [← this]; bv_omega
    · simp at h
  · simp at h

theorem Term.eval_regs {t : Term} (h : t.readsCell = false) (regs : σ'.regs = σ.regs) :
    t.eval σ0 σ' = t.eval σ0 σ := by
  cases t with
  | «at» q k => cases q with
    | reg r => simp [Term.eval, valueAt, regs]
    | cell o => simp [Term.readsCell] at h
  | _ => rfl

theorem Sym.havocCells_agree (hA : Agree σ0 σ S) (regs : σ'.regs = σ.regs)
    (flags : σ'.flags = σ.flags) : Agree σ0 σ' S.havocCells := by
  constructor
  · intro q t h
    cases q with
    | cell o => simp [Sym.havocCells] at h
    | reg r =>
      simp only [Sym.havocCells, Option.filter_eq_some_iff] at h
      obtain ⟨h, hc⟩ := h
      rw [Term.eval_regs (by simpa using hc) regs, hA.1 _ _ h]
      simp [valueAt, regs]
  · intro f h
    simp only [Sym.havocCells, Option.filter_eq_some_iff] at h
    obtain ⟨h, hc⟩ := h
    have := hA.2 f h
    cases f with
    | sub a b =>
      simp [FlagTerm.readsCell] at hc
      simp only [FlagTerm.holds] at this ⊢
      rw [flags, Term.eval_regs hc.1 regs, Term.eval_regs hc.2 regs]; exact this
    | result t =>
      simp [FlagTerm.readsCell] at hc
      simp only [FlagTerm.holds] at this ⊢
      rw [flags, Term.eval_regs hc regs]; exact this

theorem Sym.load_agree (hA : Agree σ0 σ S) (ha : ∀ o, a = some o → addr = σ0.regs 31 + o)
    (hx : x = σ.mem addr) : Agree σ0 (σ.setReg t x) (S.load t a) := by
  cases a with
  | none => exact S.havoc_agree hA (same_setReg t x) rfl
  | some o =>
    refine S.assign_agree hA (same_setReg t x) ?_ rfl
    rw [valueAt_setReg_self, S.term_eval hA, hx, ha o rfl]; rfl

theorem Sym.storeAt_agree (hA : Agree σ0 σ S) (ha : ∀ o, a = some o → addr = σ0.regs 31 + o)
    (hx : u.eval σ0 σ = x) : Agree σ0 (σ.store addr x) (S.storeAt a u) := by
  cases a with
  | none => exact S.havocCells_agree hA rfl rfl
  | some o =>
    exact S.assign_agree hA (same_store (ha o rfl) x) (by rw [valueAt_store_self (ha o rfl), hx]) rfl

theorem agree_flags (hA : Agree σ0 σ S) (F : Flags) (f : Option FlagTerm)
    (hf : ∀ x, f = some x → x.holds σ0 {σ with flags := F}) :
    Agree σ0 {σ with flags := F} {S with flags := f} := by
  have e : ∀ t : Term, t.eval σ0 {σ with flags := F} = t.eval σ0 σ := by
    intro t; cases t with
    | «at» q k => simp [Term.eval, valueAt_flags]
    | _ => rfl
  exact ⟨fun q t h => by rw [e, valueAt_flags]; exact hA.1 q t h, hf⟩

theorem State.setZr_ne (σ : State) (h : d ≠ 31) (x : Word) : σ.setZr d x = σ.setReg d x := by
  simp [State.setZr, h]

theorem State.setZr_31 (σ : State) (x : Word) : σ.setZr 31 x = σ := by
  simp [State.setZr]

theorem Term.eval_flags (t : Term) (F : Flags) : t.eval σ0 {σ with flags := F} = t.eval σ0 σ := by
  cases t with
  | «at» q k => simp [Term.eval, valueAt_flags]
  | _ => rfl

theorem Sym.step_exec (hS : S.step i = some S') (hA : Agree σ0 σ S) (hx : exec σ i = some σ1) :
    Agree σ0 σ1 S' := by
  cases i with
  | addImm setFlags sub d n imm =>
    simp only [exec] at hx
    simp only [Sym.step] at hS
    have hr : ((S.term (.reg n)).plus (if sub then -imm else imm)).eval σ0 σ =
        if sub then σ.regs n - imm else σ.regs n + imm := by
      rw [Term.eval_plus, S.term_eval hA]; cases sub <;> simp [valueAt, BitVec.sub_eq_add_neg]
    cases setFlags with
    | false =>
      simp at hx hS; subst hx hS
      exact S.assign_agree hA (same_setReg d _) (by rw [valueAt_setReg_self, hr]) rfl
    | true =>
      by_cases hd : d = 31
      · simp [hd] at hx hS; subst hx hS
        rw [State.setZr_31]
        apply agree_flags hA
        intro x hx
        cases sub <;> simp at hx <;> subst hx <;>
          simp only [FlagTerm.holds, Term.eval_flags, Term.eval_plus, S.term_eval hA] <;>
          simp [valueAt, Term.eval, subFlags, addFlags] <;> rfl
      · simp [hd] at hx hS; subst hx hS
        rw [State.setZr_ne _ hd]
        have get := S.assign_get hA
          (same_flags_setReg d _ (if sub then subFlags (σ.regs n) imm else addFlags (σ.regs n) imm))
          (by rw [valueAt_setReg_self, hr]) (u := (S.term (.reg n)).plus (if sub then -imm else imm))
        refine ⟨get, fun x hx => ?_⟩
        simp at hx; subst hx
        have := Sym.term_eval' get (.reg d)
        rw [valueAt_setReg_self] at this
        simp only [FlagTerm.holds, this]
        cases sub <;> simp [State.setReg, subFlags, addFlags]
  | subsReg d n m =>
    simp only [exec] at hx
    simp only [Sym.step] at hS
    by_cases hd : d = 31
    · simp [hd] at hx hS; subst hx hS
      rw [State.setZr_31]
      apply agree_flags hA
      intro x hx; simp at hx; subst hx
      simp [FlagTerm.holds, Term.eval_flags, S.zr_eval hA]
    · simp [hd] at hx hS; subst hx hS
      rw [State.setZr_ne _ hd]
      exact ⟨S.havoc_get hA (same_flags_setReg d _ _), fun x hx => by simp at hx⟩
  | addsReg d n m =>
    simp only [exec] at hx
    simp only [Sym.step] at hS
    by_cases hd : d = 31
    · simp [hd] at hS
    · simp [hd] at hx hS; subst hx hS
      rw [State.setZr_ne _ hd]
      refine ⟨S.havoc_get hA (same_flags_setReg d _ _), fun x hx => ?_⟩
      simp at hx; subst hx
      simp [FlagTerm.holds, Term.eval, valueAt, State.setReg, upd, addFlags]
  | movReg d m =>
    simp only [exec] at hx
    simp only [Sym.step] at hS
    by_cases hd : d = 31
    · simp [hd] at hx hS; subst hx hS; rw [State.setZr_31]; exact hA
    · simp [hd] at hx hS; subst hx hS
      rw [State.setZr_ne _ hd]
      exact S.assign_agree hA (same_setReg d _) (by rw [valueAt_setReg_self, S.zr_eval hA]) rfl
  | movWide invert keep d imm shift =>
    simp only [exec] at hx
    simp only [Sym.step] at hS
    simp at hx hS; subst hx hS
    split
    · rename_i old _ h
      have := S.term_eval hA (.reg d)
      rw [h] at this; simp [Term.eval, valueAt] at this
      exact S.assign_agree hA (same_setReg d _) (by rw [valueAt_setReg_self, this]; rfl) rfl
    · exact S.assign_agree hA (same_setReg d _) (by rw [valueAt_setReg_self]; simp [wide, Term.eval]) rfl
    · exact S.havoc_agree hA (same_setReg d _) rfl
  | single load wb t n offset =>
    simp only [exec] at hx
    simp only [Sym.step] at hS
    by_cases guard : load = true ∧ wb ≠ 0 ∧ t = n
    · simp [guard] at hS
    simp only [guard, ↓reduceIte] at hS
    simp at hx hS; subst hx hS
    have ha : ∀ o, S.cellOf n (if wb = 1 then 0 else offset) = some o →
        (if wb = 1 then σ.regs n else σ.regs n + offset) = σ0.regs 31 + o := by
      intro o h; rw [← S.cellOf_some hA h]; split <;> simp
    have h1 : Agree σ0 (if load then σ.setReg t (σ.mem (if wb = 1 then σ.regs n else σ.regs n + offset))
        else σ.store (if wb = 1 then σ.regs n else σ.regs n + offset) (σ.zr t))
        (if load then S.load t (S.cellOf n (if wb = 1 then 0 else offset))
        else S.storeAt (S.cellOf n (if wb = 1 then 0 else offset)) (S.zr t)) := by
      cases load
      · exact S.storeAt_agree hA ha (S.zr_eval hA t)
      · exact S.load_agree hA ha rfl
    have hn : ∀ (hw : wb ≠ 0), (if load then σ.setReg t (σ.mem (if wb = 1 then σ.regs n else σ.regs n + offset))
        else σ.store (if wb = 1 then σ.regs n else σ.regs n + offset) (σ.zr t)).regs n =
        σ.regs n := by
      intro hw
      cases load
      · rfl
      · have : t ≠ n := fun e => guard ⟨rfl, hw, e⟩
        simp [State.setReg, upd, Ne.symm this]
    generalize (if load then σ.setReg t (σ.mem (if wb = 1 then σ.regs n else σ.regs n + offset))
        else σ.store (if wb = 1 then σ.regs n else σ.regs n + offset) (σ.zr t)) = σm at h1 hn ⊢
    generalize (if load then S.load t (S.cellOf n (if wb = 1 then 0 else offset))
        else S.storeAt (S.cellOf n (if wb = 1 then 0 else offset)) (S.zr t)) = S1 at h1 ⊢
    by_cases hw : wb = 0
    · simp only [hw, ↓reduceIte]; exact h1
    · simp only [hw, ↓reduceIte]
      refine Sym.assign_agree h1 (same_setReg n _) ?_ rfl
      rw [valueAt_setReg_self, Term.eval_plus, Sym.term_eval h1]; simp [valueAt, hn hw]
  | pair load wb t1 t2 n offset =>
    simp only [exec] at hx
    simp only [Sym.step] at hS
    by_cases guard : load = true ∧ wb ≠ 0 ∧ (t1 = n ∨ t2 = n)
    · simp [guard] at hS
    simp only [guard, ↓reduceIte] at hS
    simp at hx hS; subst hx hS
    have ha : ∀ o, S.cellOf n (if wb = 1 then 0 else offset) = some o →
        (if wb = 1 then σ.regs n else σ.regs n + offset) = σ0.regs 31 + o := by
      intro o h; rw [← S.cellOf_some hA h]; split <;> simp
    have ha8 : ∀ o, (S.cellOf n (if wb = 1 then 0 else offset)).map (· + 8) = some o →
        (if wb = 1 then σ.regs n else σ.regs n + offset) + 8 = σ0.regs 31 + o := by
      intro o h
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨o', h, rfl⟩ := h
      rw [ha o' h, BitVec.add_assoc]
    generalize (if wb = 1 then σ.regs n else σ.regs n + offset) = a at ha ha8 ⊢
    generalize S.cellOf n (if wb = 1 then 0 else offset) = A at ha ha8 ⊢
    have h1 : Agree σ0 (if load then (σ.setReg t1 (σ.mem a)).setReg t2 (σ.mem (a + 8))
        else (σ.store a (σ.zr t1)).store (a + 8) (σ.zr t2))
        (if load then (S.load t1 A).load t2 (A.map (· + 8))
        else (S.storeAt A (S.zr t1)).storeAt (A.map (· + 8)) ((S.storeAt A (S.zr t1)).zr t2)) := by
      cases load
      · have h0 := S.storeAt_agree hA ha (S.zr_eval hA t1)
        exact Sym.storeAt_agree h0 ha8 (Sym.zr_eval h0 t2)
      · have h0 := S.load_agree hA ha (t := t1) rfl
        exact Sym.load_agree h0 ha8 rfl
    have hn : ∀ (hw : wb ≠ 0), (if load then (σ.setReg t1 (σ.mem a)).setReg t2 (σ.mem (a + 8))
        else (σ.store a (σ.zr t1)).store (a + 8) (σ.zr t2)).regs n = σ.regs n := by
      intro hw
      cases load
      · rfl
      · have e1 : t1 ≠ n := fun e => guard ⟨rfl, hw, .inl e⟩
        have e2 : t2 ≠ n := fun e => guard ⟨rfl, hw, .inr e⟩
        simp [State.setReg, upd, Ne.symm e1, Ne.symm e2]
    generalize (if load then (σ.setReg t1 (σ.mem a)).setReg t2 (σ.mem (a + 8))
        else (σ.store a (σ.zr t1)).store (a + 8) (σ.zr t2)) = σm at h1 hn ⊢
    generalize (if load then (S.load t1 A).load t2 (A.map (· + 8))
        else (S.storeAt A (S.zr t1)).storeAt (A.map (· + 8)) ((S.storeAt A (S.zr t1)).zr t2)) = S1
        at h1 ⊢
    by_cases hw : wb = 0
    · simp only [hw, ↓reduceIte]; exact h1
    · simp only [hw, ↓reduceIte]
      refine Sym.assign_agree h1 (same_setReg n _) ?_ rfl
      rw [valueAt_setReg_self, Term.eval_plus, Sym.term_eval h1]; simp [valueAt, hn hw]
  | _ => simp [exec] at hx

theorem agree_same_state (hA : Agree σ0 σ S) (regs : σ'.regs = σ.regs) (mem : σ'.mem = σ.mem)
    (flags : σ'.flags = σ.flags) : Agree σ0 σ' S := by
  have : σ' = {σ with pc := σ'.pc} := by cases σ'; cases σ; simp_all
  rw [this, agree_pc]; exact hA

theorem Sym.step_other (hS : S.step (.other d) = some S') (hA : Agree σ0 σ S)
    (regs : ∀ r, r ≠ d ∨ r = 31 → σ'.regs r = σ.regs r) (mem : σ'.mem = σ.mem)
    (flags : σ'.flags = σ.flags) : Agree σ0 σ' S' := by
  simp only [Sym.step] at hS
  simp at hS; subst hS
  split
  · exact agree_same_state hA (funext fun r => regs r (by omega)) mem flags
  · refine S.havoc_agree hA ?_ flags
    intro q ne
    cases q with
    | reg r => simp at ne; exact regs r (.inl ne)
    | cell o => simp [valueAt, mem]

theorem called_mem (hA : Agree σ0 σ S) (sp : S.get (.reg 31) = some (.init 31 k))
    (near : keep (o - k) = true) (call : Called keep σ σ') :
    σ'.mem (σ0.regs 31 + o) = σ.mem (σ0.regs 31 + o) := by
  apply call.2.1
  have := hA.1 _ _ sp
  simp [Term.eval, valueAt] at this
  rw [← this]
  have : σ0.regs 31 + o - (σ0.regs 31 + k) = o - k := by bv_omega
  rw [this]; exact near

theorem Sym.call_agree (hA : Agree σ0 σ S) (call : Called keep σ σ') :
    Agree σ0 σ' (S.call keep) := by
  have keptMem : ∀ o, S.kept keep o = true → σ'.mem (σ0.regs 31 + o) = σ.mem (σ0.regs 31 + o) := by
    intro o h
    unfold Sym.kept at h
    split at h
    · rename_i k sp; exact called_mem hA sp h call
    · simp at h
  have eval : ∀ t : Term, S.gone keep t = false → t.eval σ0 σ' = t.eval σ0 σ := by
    intro t h
    cases t with
    | «at» q k => cases q with
      | reg r => simp [Sym.gone] at h; simp [Term.eval, valueAt, call.1 r h]
      | cell o => simp [Sym.gone] at h; simp [Term.eval, valueAt, keptMem o h]
    | _ => rfl
  constructor
  · intro q t h
    cases q with
    | reg r =>
      simp only [Sym.call] at h
      split at h
      · simp at h
      · rename_i hr
        simp only [Option.filter_eq_some_iff] at h
        obtain ⟨h, g⟩ := h
        rw [eval t (by simpa using g), hA.1 _ _ h]
        simp [valueAt, call.1 r hr]
    | cell o =>
      simp only [Sym.call] at h
      split at h
      · rename_i hk
        simp only [Option.filter_eq_some_iff] at h
        obtain ⟨h, g⟩ := h
        rw [eval t (by simpa using g), hA.1 _ _ h]
        simp [valueAt, keptMem o hk]
      · simp at h
  · intro f h; simp [Sym.call] at h

/-! ## What the code tests is the LIR function's condition -/

/-- Whether block `b`'s branch condition holds, where the LIR values are `ρ`. -/
def Fn.truth (f : Fn) (b : Nat) (ρ : Nat → Word) : Bool :=
  match (f.block b).last with
  | .branch c _ _ => ρ c != 0
  | _ => false

/-- What the LIR function's values are: the constants, the entry's arguments as the
caller passes them, and the comparison block `b` branches on. -/
structure Valid (f : Fn) (b : Nat) (ρ : Nat → Word) (σ0 : State) : Prop where
  consts : ∀ v c, List.lookup v f.consts = some c → ρ v = c
  args : ∀ v r, (v, r) ∈ f.args → ρ v = σ0.regs r
  less : ∀ c y n x z, (f.block b).last = .branch c y n →
    List.lookup c (f.block b).defs = some (.less x z) → (ρ c != 0) = (ρ x).slt (ρ z)
  equal : ∀ c y n x z, (f.block b).last = .branch c y n →
    List.lookup c (f.block b).defs = some (.equal x z) → (ρ c != 0) = (ρ x == ρ z)

/-- The allocator's promise: at word `q`, place `l` holds value `v`. -/
def Contract (σ0 : State) (ρ : Nat → Word) (rs : List Read) (σ : State) : Prop :=
  ∀ q l v, (q, l, v) ∈ rs → σ.pc = q → valueAt σ0 σ l = ρ v

theorem Contract.mono (sub : ∀ x ∈ rs, x ∈ rs') (h : Contract σ0 ρ rs' σ) : Contract σ0 ρ rs σ :=
  fun q l v m pc => h q l v (sub _ m) pc

theorem or_some {o o' : Option α} (h : o.or o' = some a) : o = some a ∨ o' = some a := by
  cases o <;> simp_all

variable {f : Fn} {ρ : Nat → Word}

theorem Fn.denote_sound (h : f.denote S q t v = some (k, rs)) (hv : Valid f b ρ σ0)
    (hA : Agree σ0 σ S) (pc : σ.pc = q) (hc : Contract σ0 ρ rs σ) : t.eval σ0 σ = ρ v + k := by
  unfold Fn.denote at h
  rcases or_some h with h | h
  · simp only [Option.map_eq_some_iff] at h
    obtain ⟨k', hk, e⟩ := h
    simp at e; obtain ⟨rfl, rfl⟩ := e
    unfold Fn.known at hk
    cases t with
    | lit m =>
      simp only [Option.map_eq_some_iff] at hk
      obtain ⟨c, hc, rfl⟩ := hk
      simp only [Term.eval, hv.consts v c hc]; bv_omega
    | init r m =>
      by_cases ha : (v, r) ∈ f.args
      · simp [ha] at hk; subst hk; simp [Term.eval, hv.args v r ha]
      · simp [ha] at hk
    | «at» => simp at hk
  · unfold Fn.held at h
    simp only [Option.bind_eq_some_iff, Option.map_eq_some_iff] at h
    obtain ⟨l, -, k', hk, e⟩ := h
    simp at e; obtain ⟨rfl, rfl⟩ := e
    have read := hc q l v (by simp) pc
    rcases or_some hk with hk | hk
    · rw [Term.eval_minus hk]; simp [Term.eval, read]
    · rw [Term.eval_minus hk, S.term_eval hA, read]

theorem Fn.pair_sound (h : f.pair S q a z x y = some (k, rs)) (hv : Valid f b ρ σ0)
    (hA : Agree σ0 σ S) (pc : σ.pc = q) (hc : Contract σ0 ρ rs σ) :
    a.eval σ0 σ = ρ x + k ∧ z.eval σ0 σ = ρ y + k := by
  unfold Fn.pair at h
  split at h
  · rename_i k1 r1 k2 r2 h1 h2
    split at h
    · simp at h; obtain ⟨rfl, rfl⟩ := h
      rename_i e; subst e
      exact ⟨f.denote_sound h1 hv hA pc (hc.mono (by simp_all)),
        f.denote_sound h2 hv hA pc (hc.mono (by simp_all))⟩
    · simp at h
  · simp at h

theorem Fn.means_sound (h : f.means b S q rel = some (s, rs)) (hv : Valid f b ρ σ0)
    (hA : Agree σ0 σ S) (pc : σ.pc = q) (hc : Contract σ0 ρ rs σ) :
    rel.holds σ0 σ = (f.truth b ρ == s) := by
  unfold Fn.means at h
  split at h
  · rename_i c y n last
    have truth : f.truth b ρ = (ρ c != 0) := by simp [Fn.truth, last]
    rw [truth]
    have h' := or_some h
    clear h
    rcases h' with h | h
    · cases rel with
      | lt a z =>
        simp only [Fn.byDef] at h
        split at h
        · rename_i x w hd
          simp only [Option.bind_eq_some_iff] at h
          obtain ⟨⟨k, rs'⟩, hp, h⟩ := h
          split at h
          · rename_i hk; simp at hk; subst hk
            simp at h; obtain ⟨rfl, rfl⟩ := h
            obtain ⟨ha, hz⟩ := f.pair_sound hp hv hA pc hc
            simp only [Rel.holds, ha, hz, hv.less c y n x w last hd]
            bv_decide
          · simp at h
        · simp at h
      | eq a z =>
        simp only [Fn.byDef] at h
        split at h
        · rename_i x w hd
          simp only [Option.map_eq_some_iff] at h
          obtain ⟨⟨k, rs'⟩, hp, e⟩ := h
          simp at e; obtain ⟨rfl, rfl⟩ := e
          have eq := hv.equal c y n x w last hd
          rcases or_some hp with hp | hp
          · obtain ⟨ha, hz⟩ := f.pair_sound hp hv hA pc hc
            simp only [Rel.holds, ha, hz, eq]
            bv_decide
          · obtain ⟨ha, hz⟩ := f.pair_sound hp hv hA pc hc
            simp only [Rel.holds, ha, hz, eq]
            bv_decide
        · simp at h
    · cases rel with
      | lt => simp [Fn.byZero] at h
      | eq a z =>
        simp only [Fn.byZero] at h
        split at h
        · rename_i hz; subst hz
          simp only [Option.bind_eq_some_iff] at h
          obtain ⟨⟨k, rs'⟩, hd, h⟩ := h
          split at h
          · rename_i hk; simp at hk; subst hk
            simp at h; obtain ⟨rfl, rfl⟩ := h
            have := f.denote_sound hd hv hA pc hc
            simp only [Rel.holds]; rw [this]; simp only [Term.eval]
            bv_decide
          · simp at h
        · simp at h
  · simp at h

theorem tested_sound (hA : Agree σ0 σ S) (h : tested S.flags c = some (rel, pos)) :
    condHolds c σ.flags = (rel.holds σ0 σ == pos) := by
  unfold tested at h
  split at h <;> simp at h <;> obtain ⟨rfl, rfl⟩ := h <;>
    (have hf := hA.2 _ ‹_›) <;> simp only [FlagTerm.holds] at hf
  all_goals first
    | (rw [hf]; simp only [condHolds, subFlags, Rel.holds, Term.eval]; bv_decide)
    | (obtain ⟨hn, hz⟩ := hf; simp only [condHolds, Rel.holds, hn, hz, Term.eval]; bv_decide)

theorem Fn.learn_sound {kn : Option Bool} (h : f.learn b S q test taken kn = (rs, r)) (hv : Valid f b ρ σ0)
    (hA : Agree σ0 σ S) (pc : σ.pc = q) (hc : Contract σ0 ρ rs σ)
    (ht : ∀ rel pos, test = some (rel, pos) → taken = (rel.holds σ0 σ == pos))
    (hk : ∀ x, kn = some x → x = f.truth b ρ) :
    ∃ k', r = some k' ∧ ∀ x, k' = some x → x = f.truth b ρ := by
  unfold Fn.learn at h
  split at h
  · rename_i holds rs' e
    simp only [Option.bind_eq_some_iff, Option.map_eq_some_iff] at e
    obtain ⟨⟨rel, pos⟩, htest, ⟨s, rs2⟩, hm, e⟩ := e
    simp at e; obtain ⟨rfl, rfl⟩ := e
    have hrs : rs2 = rs := by cases kn <;> simp at h <;> exact h.1
    subst hrs
    have hholds : ((taken == pos) == s) = f.truth b ρ := by
      rw [ht rel pos htest, f.means_sound hm hv hA pc hc]
      cases f.truth b ρ <;> cases s <;> cases pos <;> rfl
    cases kn with
    | none =>
      simp at h; subst h
      exact ⟨some ((taken == pos) == s), rfl, fun x e => by simp at e; rw [← e, hholds]⟩
    | some x =>
      have := hk x rfl
      simp at h; subst h
      exact ⟨some x, by simp [this, hholds], hk⟩
  · simp at h; obtain ⟨-, rfl⟩ := h
    exact ⟨kn, rfl, hk⟩

/-- The blocks the LIR function goes to from block `b`, past empty blocks, where its
condition holds as `holds` says. -/
def Fn.chosen (f : Fn) (b : Nat) (holds : Bool) : List Nat :=
  match (f.block b).last with
  | .jump e => f.reach e.target
  | .branch _ y n => f.reach (if holds then y else n).target
  | .ret _ => []

theorem Fn.next_chosen {kn : Option Bool} (hk : ∀ x, kn = some x → x = T) (h : t ∈ f.next b kn) :
    t ∈ f.chosen b T := by
  unfold Fn.next at h
  unfold Fn.chosen
  split at h <;> rename_i e <;> simp only [e]
  · exact h
  · have := hk true rfl; subst this; simpa using h
  · have := hk false rfl; subst this; simpa using h
  · cases T <;> simp_all
  · exact h

theorem Reaches.mono {P : Prog} {ok ok' goal : State → Prop} (sub : ∀ σ, ok' σ → ok σ)
    (h : Reaches P ok goal σ) : Reaches P ok' goal σ := by
  induction h with
  | goal g => exact .goal g
  | step ex _ ih => exact .step (fun o => ex (sub _ o)) (fun o σ' s => ih (sub _ o) σ' s)

theorem Step.of_exec {P : Prog} (hf : P.fetch σ.pc = i) (hx : exec σ i = some σ1)
    (hs : Step P σ σ') : σ' = {σ1 with pc := σ.pc + 1} := by
  cases hs with
  | exact h => rw [hf, hx] at h; cases h; rfl
  | other h => rw [hf] at h; subst h; simp [exec] at hx
  | call h => rcases h with ⟨h, -⟩ | ⟨n, h⟩ <;> rw [hf] at h <;> subst h <;> simp [exec] at hx
  | b h => rw [hf] at h; subst h; simp [exec] at hx
  | bcond h => rw [hf] at h; subst h; simp [exec] at hx
  | cbz h => rw [hf] at h; subst h; simp [exec] at hx

theorem Step.of_b {P : Prog} (hf : P.fetch σ.pc = .b t) (hs : Step P σ σ') : σ' = jumpTo σ t := by
  cases hs with
  | exact h => rw [hf] at h; simp [exec] at h
  | other h => rw [hf] at h; cases h
  | call h => rcases h with ⟨h, -⟩ | ⟨n, h⟩ <;> rw [hf] at h <;> cases h
  | b h => rw [hf] at h; cases h; rfl
  | bcond h => rw [hf] at h; cases h
  | cbz h => rw [hf] at h; cases h

theorem Step.of_bcond {P : Prog} (hf : P.fetch σ.pc = .bcond c t) (hs : Step P σ σ') :
    σ' = if condHolds c σ.flags then jumpTo σ t else {σ with pc := σ.pc + 1} := by
  cases hs with
  | exact h => rw [hf] at h; simp [exec] at h
  | other h => rw [hf] at h; cases h
  | call h => rcases h with ⟨h, -⟩ | ⟨n, h⟩ <;> rw [hf] at h <;> cases h
  | b h => rw [hf] at h; cases h
  | bcond h => rw [hf] at h; cases h; rfl
  | cbz h => rw [hf] at h; cases h

theorem Step.of_cbz {P : Prog} (hf : P.fetch σ.pc = .cbz nonzero r t) (hs : Step P σ σ') :
    σ' = if (σ.zr r ≠ 0) = nonzero then jumpTo σ t else {σ with pc := σ.pc + 1} := by
  cases hs with
  | exact h => rw [hf] at h; simp [exec] at h
  | other h => rw [hf] at h; cases h
  | call h => rcases h with ⟨h, -⟩ | ⟨n, h⟩ <;> rw [hf] at h <;> cases h
  | b h => rw [hf] at h; cases h
  | bcond h => rw [hf] at h; cases h
  | cbz h => rw [hf] at h; cases h; rfl

theorem Step.of_call {P : Prog} (hf : P.fetch σ.pc = .bl ∨ ∃ n, P.fetch σ.pc = .blr n)
    (hs : Step P σ σ') : Called P.keep σ σ' := by
  rcases hf with hf | ⟨n, hf⟩ <;> cases hs with
  | exact h => rw [hf] at h; simp [exec] at h
  | other h => rw [hf] at h; cases h
  | call _ h => exact h
  | b h => rw [hf] at h; cases h
  | bcond h => rw [hf] at h; cases h
  | cbz h => rw [hf] at h; cases h

theorem Step.of_other {P : Prog} (hf : P.fetch σ.pc = .other d) (hs : Step P σ σ') :
    (∀ r, r ≠ d ∨ r = 31 → σ'.regs r = σ.regs r) ∧ σ'.mem = σ.mem ∧ σ'.flags = σ.flags ∧
      σ'.pc = σ.pc + 1 := by
  cases hs with
  | exact h => rw [hf] at h; simp [exec] at h
  | other h regs mem flags pc => rw [hf] at h; cases h; exact ⟨regs, mem, flags, pc⟩
  | call h => rcases h with ⟨h, -⟩ | ⟨n, h⟩ <;> rw [hf] at h <;> cases h
  | b h => rw [hf] at h; cases h
  | bcond h => rw [hf] at h; cases h
  | cbz h => rw [hf] at h; cases h

/-! ## Each block's code keeps the LIR function's control flow -/

/-- Where a block's code ends: where a block the LIR function goes to starts, in the
state the checker gives that block, or leaving the function with x19 to x30 and SP as
they were at the entry, where the block returns. -/
def Fn.Goal (f : Fn) (frame : List (Place × Term)) (b : Nat) (ρ : Nat → Word) (σ0 σ : State) :
    Prop :=
  (∃ t ∈ f.chosen b (f.truth b ρ), σ.pc = f.start t ∧ Agree σ0 σ (Sym.ofSpec (f.spec frame t))) ∨
  ((f.prog.fetch σ.pc = .ret ∧ f.leaves b false = true) ∨
    ((∃ t, f.prog.fetch σ.pc = .b t) ∧ σ.pc ∈ f.calls ∧ f.leaves b true = true)) ∧
    ∀ i < 13, σ.regs (19 + i) = σ0.regs (19 + i)

theorem lookup_mem {l : List (α × β)} [BEq α] [LawfulBEq α] (h : List.lookup a l = some b) :
    (a, b) ∈ l := by
  induction l with
  | nil => simp at h
  | cons x l ih =>
    obtain ⟨x, y⟩ := x
    simp only [List.lookup] at h
    split at h
    · rename_i e; simp at e h; subst e h; simp
    · exact List.mem_cons_of_mem _ (ih h)

theorem Sym.meets_agree (hA : Agree σ0 σ S) (h : S.meets spec = true) :
    Agree σ0 σ (Sym.ofSpec spec) := by
  refine ⟨fun p t hp => ?_, fun x hx => by simp [Sym.ofSpec] at hx⟩
  simp only [Sym.ofSpec] at hp
  have := List.all_eq_true.1 h _ (lookup_mem hp)
  simp at this
  exact hA.1 p t this

theorem Sym.restored_regs (hA : Agree σ0 σ S) (h : S.restored = true) :
    ∀ i < 13, σ.regs (19 + i) = σ0.regs (19 + i) := by
  intro i hi
  have := List.all_eq_true.1 h i (by simpa using hi)
  simp at this
  have := hA.1 _ _ this
  simpa [Term.eval, valueAt] using this.symm

theorem exec_some (hS : S.step i = some S') (ho : ∀ d, i ≠ .other d) :
    ∃ σ1, exec σ i = some σ1 := by
  cases i <;> simp [Sym.step] at hS <;> simp [exec] <;> try split <;> simp
  exact ho _ rfl

theorem walk_step {α : Type} {k : Sym → Option α} {x : α} (o : Option Sym)
    (h : (match o with | some S' => k S' | none => none) = some x) :
    ∃ S', o = some S' ∧ k S' = some x := by
  cases o with
  | none => simp at h
  | some S' => exact ⟨S', rfl, h⟩

theorem Fn.straight {ok goal : State → Prop} (hS : S.step i = some S')
    (hf : f.prog.fetch σ.pc = i) (hx : exec σ i = some σ1) (hA : Agree σ0 σ S)
    (cont : ∀ σ', Agree σ0 σ' S' → σ'.pc = σ.pc + 1 → Reaches f.prog ok goal σ') :
    Reaches f.prog ok goal σ :=
  .step (fun _ => ⟨_, Step.exact (by rw [hf]; exact hx)⟩) fun _ σ' hs => by
    rw [Step.of_exec hf hx hs]
    exact cont _ ((agree_pc _).2 (S.step_exec hS hA hx)) rfl

theorem Fn.walk_sound {frame : List (Place × Term)} (hv : Valid f b ρ σ0) (fuel : Nat) :
    ∀ (S : Sym) (pc : Nat) (first : Bool) (kn : Option Bool) (rs : List Read) (σ : State),
    f.walk frame b fuel S pc first kn = some rs → Agree σ0 σ S → σ.pc = pc →
    (∀ x, kn = some x → x = f.truth b ρ) →
    Reaches f.prog (Contract σ0 ρ rs) (f.Goal frame b ρ σ0) σ := by
  induction fuel with
  | zero => intro S pc first kn rs σ h; simp [Fn.walk] at h
  | succ fuel ih =>
    intro S pc first kn rs σ h hA hpc hk
    subst hpc
    unfold Fn.walk at h
    generalize hi : f.prog.fetch σ.pc = i at h
    simp only [] at h
    split at h
    · rename_i moved
      simp at h; subst h
      apply Reaches.goal
      left
      obtain ⟨t, ht, e⟩ := List.any_eq_true.1 moved
      simp at e
      exact ⟨t, f.next_chosen hk ht, e.1.1.symm, S.meets_agree hA e.1.2⟩
    -- One way out of a conditional branch.
    have way : ∀ test taken pc' r σ',
        (match f.learn b S σ.pc test taken kn with
          | (rs, some known') => Option.map (fun x => rs ++ x) (f.walk frame b fuel S pc' false known')
          | (rs, none) => some rs) = some r →
        Contract σ0 ρ r σ → (∀ rel pos, test = some (rel, pos) → taken = (rel.holds σ0 σ == pos)) →
        Agree σ0 σ' S → σ'.pc = pc' → Reaches f.prog (Contract σ0 ρ r) (f.Goal frame b ρ σ0) σ' := by
      intro test taken pc' r σ' hw hc ht hA' hpc'
      split at hw
      · rename_i rs' k' hl
        simp only [Option.map_eq_some_iff] at hw
        obtain ⟨sub, hsub, rfl⟩ := hw
        obtain ⟨k'', e, hk'⟩ := f.learn_sound hl hv hA rfl (hc.mono (by simp_all)) ht hk
        cases e
        exact (ih S pc' false k' sub σ' hsub hA' hpc' hk').mono
          fun _ c => c.mono (by simp_all)
      · rename_i rs' hl
        obtain ⟨k'', e, -⟩ := f.learn_sound hl hv hA rfl (by simp at hw; subst hw; exact hc) ht hk
        cases e
    cases i <;> simp only [Bool.false_and, Bool.true_and, Bool.false_eq_true, ↓reduceIte] at h
    case b t =>
      split at h
      · simp at h
      split at h
      · rename_i call
        split at h
        · rename_i e
          simp at h e; subst h
          exact .goal (.inr ⟨.inr ⟨⟨t, hi⟩, call, e.1⟩, S.restored_regs hA e.2⟩)
        · simp at h
      · rename_i call
        split at h
        · rename_i nonneg
          refine .step (fun _ => ⟨_, Step.b hi call nonneg⟩) fun _ σ' hs => ?_
          rw [Step.of_b hi hs]
          exact ih _ _ _ _ _ _ h ((agree_pc _).2 hA) rfl hk
        · simp at h
    case bl =>
      split at h
      · simp at h
      split at h
      · rename_i call
        refine .step (fun _ => ⟨{σ with pc := σ.pc + 1},
          Step.call (.inl ⟨hi, call.1⟩) ⟨fun _ _ => rfl, fun _ _ => rfl, rfl⟩⟩)
          fun _ σ' hs => ?_
        have called := Step.of_call (.inl hi) hs
        exact ih _ _ _ _ _ _ h (S.call_agree hA called) called.2.2 hk
      · simp at h
    case blr n =>
      split at h
      · simp at h
      split at h
      case isFalse => simp at h
      refine .step (fun _ => ⟨{σ with pc := σ.pc + 1},
        Step.call (.inr ⟨n, hi⟩) ⟨fun _ _ => rfl, fun _ _ => rfl, rfl⟩⟩)
        fun _ σ' hs => ?_
      have called := Step.of_call (.inr ⟨n, hi⟩) hs
      exact ih _ _ _ _ _ _ h (S.call_agree hA called) called.2.2 hk
    case ret =>
      split at h
      · rename_i e
        simp at h e; subst h
        exact .goal (.inr ⟨.inl ⟨hi, e.1⟩, S.restored_regs hA e.2⟩)
      · simp at h
    case bcond c t =>
      split at h
      · simp at h
      split at h
      · simp at h
      rename_i nonneg
      split at h
      · rename_i r1 r2 h1 h2
        simp at h; subst h
        refine .step (fun _ => ⟨_, Step.bcond hi (by omega)⟩) fun ok σ' hs => ?_
        rw [Step.of_bcond hi hs]
        have ht : ∀ taken, condHolds c σ.flags = taken →
            ∀ rel pos, tested S.flags c = some (rel, pos) → taken = (rel.holds σ0 σ == pos) :=
          fun taken e rel pos h => e ▸ tested_sound hA h
        split
        · rename_i e
          exact (way _ true _ r1 _ h1 (ok.mono fun _ x => List.mem_append_left _ x) (ht true e) ((agree_pc _).2 hA) rfl).mono
            fun _ c => c.mono fun _ x => List.mem_append_left _ x
        · rename_i e
          exact (way _ false _ r2 _ h2 (ok.mono fun _ x => List.mem_append_right _ x) (ht false (by simpa using e))
            ((agree_pc _).2 hA) rfl).mono fun _ c => c.mono fun _ x => List.mem_append_right _ x
      · simp at h
    case cbz nonzero r t =>
      split at h
      · simp at h
      split at h
      · simp at h
      rename_i nonneg
      split at h
      · rename_i r1 r2 h1 h2
        simp at h; subst h
        refine .step (fun _ => ⟨_, Step.cbz hi (by omega)⟩) fun ok σ' hs => ?_
        rw [Step.of_cbz hi hs]
        have ht : ∀ rel pos, some (Rel.eq (S.zr r) (.lit 0), !nonzero) = some (rel, pos) →
            ((σ.zr r != 0) == nonzero) = (rel.holds σ0 σ == pos) := by
          intro rel pos h
          simp only [Option.some.injEq, Prod.mk.injEq] at h
          obtain ⟨rfl, rfl⟩ := h
          simp only [Rel.holds]
          rw [S.zr_eval hA]
          by_cases z : σ.zr r = 0 <;> cases nonzero <;> simp [z, Term.eval, bne]
        have cond : ((σ.zr r ≠ 0) = (nonzero = true)) ↔ ((σ.zr r != 0) == nonzero) = true := by
          by_cases z : σ.zr r = 0 <;> cases nonzero <;> simp [z]
        by_cases e : ((σ.zr r != 0) == nonzero) = true
        · rw [ite_eq_left (cond.2 e)]
          exact (way _ true _ r1 _ h1 (ok.mono fun _ x => List.mem_append_left _ x)
            (fun rel pos h => e ▸ ht rel pos h) ((agree_pc _).2 hA) rfl).mono
            fun _ c => c.mono fun _ x => List.mem_append_left _ x
        · rw [ite_eq_right (mt cond.1 e)]
          exact (way _ false _ r2 _ h2 (ok.mono fun _ x => List.mem_append_right _ x)
            (fun rel pos h => by rw [← ht rel pos h]; simpa using e) ((agree_pc _).2 hA) rfl).mono
            fun _ c => c.mono fun _ x => List.mem_append_right _ x
      · simp at h
    case other d =>
      split at h
      · rename_i S' hS
        refine .step (fun _ => ⟨{σ with pc := σ.pc + 1},
          Step.other hi (fun _ _ => rfl) rfl rfl rfl⟩) fun _ σ' hs => ?_
        obtain ⟨regs, mem, flags, pc'⟩ := Step.of_other hi hs
        exact ih _ _ _ _ _ _ h (S.step_other hS hA regs mem flags) pc' hk
      · simp at h
    case unknown => simp [Sym.step] at h
    case movReg d m =>
      generalize hS : S.step (.movReg d m) = o at h
      obtain ⟨S', rfl, h⟩ := walk_step o h
      obtain ⟨σ1, hx⟩ := exec_some (σ := σ) hS (by intro d e; cases e)
      exact f.straight hS hi hx hA fun σ' hA' pc' => ih _ _ _ _ _ _ h hA' pc' hk
    case movWide invert keep d imm shift =>
      generalize hS : S.step (.movWide invert keep d imm shift) = o at h
      obtain ⟨S', rfl, h⟩ := walk_step o h
      obtain ⟨σ1, hx⟩ := exec_some (σ := σ) hS (by intro d e; cases e)
      exact f.straight hS hi hx hA fun σ' hA' pc' => ih _ _ _ _ _ _ h hA' pc' hk
    all_goals
      obtain ⟨S', hS, h⟩ := walk_step (S.step _) h
      obtain ⟨σ1, hx⟩ := exec_some (σ := σ) hS (by intro d e; cases e)
      exact f.straight hS hi hx hA fun σ' hA' pc' => ih _ _ _ _ _ _ h hA' pc' hk

/-- The code `accepts` admits for a block, started where the block's code starts in a
state that agrees with what the checker gives the block, reaches a block the LIR
function goes to, in what the checker gives that block, or restores x19 to x30 and SP
and leaves the function where the block returns, as long as the allocator keeps each
value where it says at the words the checker reads it. A block's end state is the next
block's start state, so the blocks' theorems chain into runs of the whole function. -/
theorem block_sound (accepted : f.accepts = true) (hb : b < f.blocks.length)
    (hv : Valid f b ρ σ0) (pc : σ.pc = f.start b)
    (hA : Agree σ0 σ (Sym.ofSpec (f.spec f.frame b))) :
    ∃ rs, Reaches f.prog (Contract σ0 ρ rs) (f.Goal f.frame b ρ σ0) σ := by
  unfold Fn.accepts at accepted
  simp only [Bool.and_eq_true, List.all_eq_true, List.mem_range] at accepted
  obtain ⟨rs, h⟩ := Option.isSome_iff_exists.1 (accepted.2 b hb)
  exact ⟨rs, f.walk_sound hv _ _ _ _ _ _ σ h hA pc (by simp)⟩

/-- The entry block's code starts at the function's first word. -/
theorem entry_start (accepted : f.accepts = true) : f.start 0 = 0 := by
  unfold Fn.accepts at accepted
  simp only [Bool.and_eq_true, decide_eq_true_eq] at accepted
  exact accepted.1.2

/-- At the entry, the state agrees with what the checker gives the entry block. -/
theorem entry_agree (frame : List (Place × Term)) : Agree σ0 σ0 (Sym.ofSpec (f.spec frame 0)) := by
  refine ⟨fun p t h => ?_, fun x h => by simp [Sym.ofSpec] at h⟩
  have := lookup_mem h
  simp [Fn.spec] at this
  obtain ⟨r, -, rfl, rfl⟩ := this
  simp [Term.eval, valueAt]

end control
