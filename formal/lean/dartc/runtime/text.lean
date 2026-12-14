import Std
import dartc.runtime.arguments

namespace interpolation

abbrev Word := BitVec 64
abbrev Bytes := List Nat

-- Interpolation uses one literal before each value and one at the end.
-- A decimal rendering must round trip under the command parser.
def decimal (ds : Bytes) (x : Word) : Bool :=
  let magnitude := if x.toInt < 0 then ds.drop 1 else ds
  decide (ds.length ≤ 20 ∧ magnitude ≠ [] ∧
    (x.toInt < 0 → ds.head? = some 45) ∧
    (magnitude.head? = some 48 → magnitude.length = 1)) &&
  magnitude.all (fun d => 48 ≤ d && d ≤ 57) && command.parse ds == some x

inductive Renders : List Bytes → List Word → Bytes → Prop where
  | done (s : Bytes) : Renders [s] [] s
  | step {s ds rest ss x xs} (roundtrip : command.parse ds = some x)
      (fits : ds.length ≤ 20) (next : Renders ss xs rest) :
      Renders (s :: ss) (x :: xs) (s ++ ds ++ rest)

def capacity (ss : List Bytes) (xs : List Word) : Nat :=
  (ss.map List.length).sum + 20 * xs.length

-- When writing from the right, the completed suffix leaves room for the
-- entire next conversion, including its temporary eight-byte length word.
theorem room {ss xs bs} (h : Renders ss xs bs) : bs.length ≤ capacity ss xs := by
  induction h with
  | done => simp [capacity]
  | step _ fits _ ih =>
    simp [capacity, Nat.mul_add] at ih ⊢
    omega

theorem prefixRoom {ss xs bs} (s : Bytes) (x : Word) (h : Renders ss xs bs) :
    28 + s.length + bs.length ≤ 8 + capacity (s :: ss) (x :: xs) := by
  have := room h
  simp [capacity, Nat.mul_add] at *
  omega

def join : List Bytes → List Word → List Bytes → Option Bytes
  | [s], [], [] => some s
  | s::ss, x::xs, d::ds =>
    if decimal d x then (join ss xs ds).map (s ++ d ++ ·) else none
  | _, _, _ => none

theorem join_sound {ss xs ds bs} (h : join ss xs ds = some bs) :
    Renders ss xs bs := by
  induction xs generalizing ss ds bs with
  | nil =>
    cases ss with
    | nil => simp [join] at h
    | cons s ss =>
      cases ss <;> cases ds <;> simp [join] at h
      exact h ▸ Renders.done s
  | cons x xs ih =>
    cases ss with
    | nil => simp [join] at h
    | cons s ss =>
      cases ds with
      | nil => simp [join] at h
      | cons d ds =>
        simp only [join] at h
        split at h
        · rename_i hd
          simp only [decimal, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hd
          cases e : join ss xs ds with
          | none => simp [e] at h
          | some rest =>
            simp [e] at h
            subst bs
            rw [← List.append_assoc]
            exact .step hd.2 hd.1.1.1 (ih e)
        · contradiction

def safe (size : Nat) (write : Nat × Nat) : Bool :=
  decide (write.1 + write.2 ≤ size)

def accepts (ss : List Bytes) (xs : List Word) (ds : List Bytes) (bs : Bytes)
    (size offset : Nat) (writes : List (Nat × Nat)) : Bool :=
  join ss xs ds == some bs && size == capacity ss xs + 8 &&
    offset + 8 + bs.length == size && writes.all (safe size)

theorem accepts_sound {ss xs ds bs size off writes}
    (h : accepts ss xs ds bs size off writes = true) :
    Renders ss xs bs ∧ size = capacity ss xs + 8 ∧ off + 8 + bs.length = size ∧
      ∀ w ∈ writes, w.1 + w.2 ≤ size := by
  simp only [accepts, Bool.and_eq_true, beq_iff_eq, List.all_eq_true, safe,
    decide_eq_true_eq] at h
  exact ⟨join_sound h.1.1.1, h.1.1.2, h.1.2, h.2⟩

-- Both instruction sets mask a variable count. Discard the hardware
-- result at and above the word width, after the source error edge.
theorem shift_sound (x n : Word) (h : n.slt 0 = false) :
    (if n.slt 64 then x <<< (n &&& 63) else 0) = x <<< n := by
  bv_decide

-- Keep kernel evaluation bounded even when the argument is 2^63 - 1.
theorem saturate (x n : Word) : (if n.ult 64 then x <<< n else 0) = x <<< n := by
  bv_decide

def shift (x n out : Word) : Bool :=
  out == (if n.toInt < 0 then -1 else if n.ult 64 then x <<< n else 0)

theorem shift_result {x n result} (h : shift x n result = true) :
    (n.toInt < 0 → result = -1) ∧ (0 ≤ n.toInt → result = x <<< n) := by
  simp only [shift, saturate, beq_iff_eq] at h
  split at h
  · exact ⟨fun _ => h, fun a => by omega⟩
  · exact ⟨fun a => by omega, fun _ => h⟩

-- Each logical operator either takes its short edge or visits its right
-- input exactly once. The trace lists the operands passed to gate.
def choice (x y : Int) (seen : List Int) (out : Int) : Bool :=
  let first := if x < 0 then [] else [x]
  let second := if x < 0 ∨ x = 3 then [y] else []
  seen == first ++ second && out == (if (x < 0 ∨ x = 3) ∧ y = 3 then x else y)

theorem choice_sound {x y seen out} (h : choice x y seen out = true) :
    (if x < 0 then seen = [y] else if x = 3 then seen = [x, y] else seen = [x]) ∧
    out = (if (x < 0 ∨ x = 3) ∧ y = 3 then x else y) := by
  by_cases a : x < 0
  · simpa [choice, a] using h
  · by_cases b : x = 3 <;> simpa [choice, a, b] using h

end interpolation
