-- A borrowed C string contains bytes up to, but excluding, its first NUL.
-- int.parse uses ASCII digits and an optional sign. A hex literal can
-- use all 64 bits. Compare to an unbounded natural before truncating.
namespace command

def digit (c : Nat) : Option Nat :=
  if 48 ≤ c ∧ c ≤ 57 then some (c - 48)
  else if 65 ≤ c ∧ c ≤ 70 then some (c - 55)
  else if 97 ≤ c ∧ c ≤ 102 then some (c - 87)
  else none

def digits (base : Nat) : List Nat → Nat → Option Nat
  | [], n => some n
  | c :: cs, n => do
    let d ← digit c
    guard (d < base)
    digits base cs (base * n + d)

def magnitude (negative hex : Bool) (xs : List Nat) : Option (BitVec 64) := do
  guard (!xs.isEmpty)
  let n ← digits (if hex then 16 else 10) xs 0
  guard (n ≤ if hex then 2^64 - 1 else if negative then 2^63 else 2^63 - 1)
  let w := BitVec.ofNat 64 n
  pure (if negative then -w else w)

def parse (xs : List Nat) : Option (BitVec 64) :=
  let (negative, rest) := match xs with
    | 43::s => (false, s)
    | 45::s => (true, s)
    | _ => (false, xs)
  match rest with
  | 48::120::s | 48::88::s => magnitude negative true s
  | _ => magnitude negative false rest

-- The cursor consumes a digit on every successful step. A rejected
-- prefix cannot be repaired by a later digit.
theorem monotone {base n result : Nat} {xs : List Nat} (hb : 1 ≤ base)
    (h : digits base xs n = some result) : n ≤ result := by
  induction xs generalizing n with
  | nil => simp [digits] at h; exact Nat.le_of_eq h
  | cons c cs ih =>
    cases e : digit c with
    | none => simp [digits, e] at h
    | some d =>
      by_cases ok : d < base
      · have next : digits base cs (base*n+d) = some result := by
          simpa [digits, e, guard, ok] using h
        exact Nat.le_trans (Nat.le_add_right_of_le (Nat.le_mul_of_pos_left n hb)) (ih next)
      · simp [digits, e, guard, ok] at h; contradiction

def admits (negative hex : Bool) (n d : Nat) : Prop :=
  let q := if hex then 1152921504606846975 else 922337203685477580
  let r := if hex then 15 else if negative then 8 else 7
  n < 2^63 ∧ (n < q ∨ (n = q ∧ d ≤ r))

theorem cutoff (negative hex : Bool) (n d : Nat)
    (h : d < if hex then 16 else 10) :
    admits negative hex n d ↔
    (if hex then 16 else 10) * n + d ≤
    (if hex then 2^64 - 1 else if negative then 2^63 else 2^63 - 1) := by
  cases hex <;> cases negative <;> simp [admits] at * <;> omega

-- Descriptor and vector are borrowed for the duration of the command.
-- The source has already checked the index. Only the vector pointer
-- and the selected element may be read here.
def access (descriptor data count i actual expected : Nat)
    (loads : List (Nat × Nat)) (writes : List Nat) : Bool :=
  decide (i < count ∧ actual = expected ∧
    loads = [(descriptor+8,8), (data+8*i,8)] ∧ writes = [])

theorem borrowed (h : access desc data count i result expected loads writes = true) :
    result = expected ∧ loads = [(desc+8,8), (data+8*i,8)] ∧ writes = [] ∧
    data ≤ data+8*i ∧ data+8*i+8 ≤ data+8*count := by
  obtain ⟨bound,rfl,rfl,rfl⟩ := of_decide_eq_true h
  exact ⟨rfl,rfl,rfl,by omega,by omega⟩

def accepts (argv : List (List Nat)) (index address base high status out before : Nat)
    (loads : List Nat) : Bool :=
  match argv[index]? with
  | none => false
  | some xs =>
    address == base && high == base + xs.length &&
    loads.all (fun p => decide (base ≤ p ∧ p ≤ high)) &&
    match parse xs with
    | some w => status == 1 && out == w.toNat
    | none => status == 0 && out == before

theorem checked (h : accepts argv i address base high ok result before loads = true) :
    ∃ xs, argv[i]? = some xs ∧ address = base ∧
      (∀ p ∈ loads, base ≤ p ∧ p ≤ base + xs.length) ∧
      ((ok = 1 ∧ ∃ w, parse xs = some w ∧ result = w.toNat) ∨
       (ok = 0 ∧ parse xs = none ∧ result = before)) := by
  unfold accepts at h
  split at h
  · contradiction
  next xs e =>
    refine ⟨xs, e, ?_⟩
    split at h <;> simp only [Bool.and_eq_true, beq_iff_eq,
      List.all_eq_true, decide_eq_true_eq] at h <;> grind

end command
