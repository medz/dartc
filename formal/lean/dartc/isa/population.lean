import dartc.lowering.packed
import dartc.isa.bytes

namespace population
open mir (Word)

def lane (w : Word) (i : Nat) := (w.extractLsb' (i*8) 8).cpop

def horizontal (w : Word) : Word :=
  let p := lane w
  ((p 0 + p 1) + (p 2 + p 3) + ((p 4 + p 5) + (p 6 + p 7))).zeroExtend 64

theorem eightBytes (w : Word) : horizontal w = w.cpop := by
  unfold horizontal lane
  bv_decide

-- The FMOV to D31 replaces any high lanes. Only eight lanes participate.
def arm (code : List Nat) : Option Nat := do
  let [load,0x0e205bff,0x0e31bbff,0x0e013fe0,0xd65f03c0] := code | none
  let r := load / 32 % 32
  guard (r < 8 ∧ load = 0x9e67001f + r * 32)
  return r

theorem arm_ok (h : arm code = some i) (args : Nat → Word) :
    (arm code).map (fun j => horizontal (args j)) = some (args i).cpop := by
  rw [h, Option.map_some, eightBytes]

-- Execute the scalar sum using the actual destination and scratch
-- registers. The two leaf shapes keep their literals in R11.
abbrev File := Nat → Word

inductive Op where
  | copy (d n : Nat)
  | shr (d k : Nat)
  | load (b : Nat)
  | band (d n : Nat)
  | add (d n : Nat)
  | sub (d n : Nat)
  | mul (d n : Nat)

def put (r : File) (d : Nat) (w : Word) : File := fun i => if i = d then w else r i

def step (r : File) : Op → File
  | .copy d n => put r d (r n)
  | .shr d k => put r d (r d >>> k)
  | .load b => put r 11 (BitVec.ofNat 64 (b * 0x0101010101010101))
  | .band d n => put r d (r d &&& r n)
  | .add d n => put r d (r d + r n)
  | .sub d n => put r d (r d - r n)
  | .mul d n => put r d (r d * r n)

def code (d t : Nat) : List Op := [
  .copy t d, .shr t 1, .load 0x55, .band t 11, .sub d t,
  .copy t d, .shr t 2, .load 0x33, .band t 11, .band d 11, .add d t,
  .copy t d, .shr t 4, .add d t, .load 0x0f, .band d 11,
  .load 1, .mul d 11, .shr d 56]

def rex (m r : Nat) := 0x48 + m / 8 * 4 + r / 8
def rm (m r : Nat) := 0xc0 + m % 8 * 8 + r % 8

def encode : Op → List Nat
  | .copy d n => [rex n d,0x89,rm n d]
  | .shr d k => [rex 5 d,0xc1,rm 5 d,k]
  | .load b => [0x49,0xbb] ++ List.replicate 8 b
  | .band d n => [rex n d,0x21,rm n d]
  | .add d n => [rex n d,0x01,rm n d]
  | .sub d n => [rex n d,0x29,rm n d]
  | .mul d n => [rex d n,0x0f,0xaf,rm d n]

def amd (bytes : List Nat) : Option Nat := do
  let r :: 0x89 :: m :: body := bytes | none
  guard ((r = 0x48 ∨ r = 0x4c) ∧ 192 ≤ m ∧ m < 256 ∧ m % 8 = 0)
  guard (body = (code 0 10).flatMap encode ++ [0xc3])
  indexed.argument false ((m-192)/8 + r/4%2*8)

theorem amd_ok (h : amd bytes = some i) (args : Nat → Word) (r : File) :
    (amd bytes).map (fun j => ((code 0 10).foldl step (put r 0 (args j))) 0) =
      some (args i).cpop := by
  rw [h, Option.map_some, ← packed.population]
  rfl

-- A spilled result occupies R10. Preserve RAX in XMM15 across the sum.
def spill (bytes : List Nat) := decide (bytes =
  [0x66,0x4c,0x0f,0x6e,0xf8] ++ (code 10 0).flatMap encode ++ [0x66,0x4c,0x0f,0x7e,0xf8])

def restored (bytes : List Nat) (r : File) : Option File :=
  if spill bytes then some (put ((code 10 0).foldl step r) 0 (r 0)) else none

theorem spill_ok (h : spill bytes = true) (r : File) :
    (restored bytes r).map (fun a => (a 10,a 0)) = some ((r 10).cpop,r 0) := by
  unfold restored
  simp only [h, ↓reduceIte, Option.map_some, ← packed.population]
  rfl

end population
