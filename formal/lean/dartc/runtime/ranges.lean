import dartc.optimize.blocks

/- A batch is a partition of each invocation's index domain. Claiming a
   suffix allows the cursor to decrease without an overflowing high+step. -/
namespace ranges
open mir

structure Slice where
  lo : Nat
  hi : Nat
  deriving DecidableEq, Repr

def covers : Nat → List Slice → Bool
  | n, [] => n == 0
  | n, r :: rest => decide (r.hi = n ∧ r.lo < n) && covers r.lo rest

theorem progress {n p : Nat} (pos : 0 < p) (fit : p ≤ n) :
    n - n / p < n ∧ p - 1 ≤ n - n / p := by
  have h := Nat.div_mul_le_self n p
  have q : 0 < n / p := Nat.div_pos fit pos
  have prod : n / p + (p - 1) ≤ n / p * p := by
    calc
      _ = n / p * 1 + 1 * (p - 1) := by simp
      _ ≤ n / p * 1 + n / p * (p - 1) :=
        Nat.add_le_add_left (Nat.mul_le_mul_right _ q) _
      _ = _ := by rw [← Nat.left_distrib, Nat.add_sub_of_le pos]
  omega

/-- Sum of the terms at indices n, ..., 1 in native arithmetic. -/
def total (term : Nat → Word) : Nat → Word
  | 0 => 0
  | n+1 => term (n+1) + total term n

def loop (term : Nat → Word) (lo : Nat) : Nat → Word → Word
  | 0, acc => acc
  | n+1, acc => if lo ≤ n then loop term lo n (acc + term (n+1)) else acc

theorem subtotal (f : Nat → Word) (h : lo ≤ hi) (acc : Word) :
    loop f lo hi acc = acc + total f hi - total f lo := by
  induction hi generalizing acc with
  | zero =>
    have : lo = 0 := by omega
    subst lo
    simp [loop, total]
  | succ n ih =>
    rw [loop]
    split
    · rename_i h'
      rw [ih h', total, BitVec.add_assoc]
    · have : lo = n+1 := by omega
      subst lo
      rw [BitVec.add_sub_cancel]

def combine (f : Nat → Word) (rs : List Slice) :=
  (rs.map fun r => loop f r.lo r.hi 0).sum

theorem cancel (a b : Word) : 0 + a - b + (0 + b - 0) = 0 + a - 0 := by bv_decide

theorem reduction (f : Nat → Word) (h : covers n rs = true) :
    combine f rs = loop f 0 n 0 := by
  induction rs generalizing n with
  | nil =>
    simp only [covers, beq_iff_eq] at h
    subst n
    simp [combine, loop]
  | cons r rest ih =>
    simp only [covers, Bool.and_eq_true, decide_eq_true_eq] at h
    have sub := ih h.2
    simp only [combine, List.map_cons, List.sum_cons] at *
    rw [sub, h.1.1, subtotal f (Nat.le_of_lt h.1.2), subtotal f (Nat.zero_le _),
        subtotal f (Nat.zero_le _)]
    rw [total]
    exact cancel _ _

theorem order (f : Nat → Word) (h : xs.Perm ys) :
    combine f xs = combine f ys := by
  induction h with
  | nil => rfl
  | cons _ _ ih => simp only [combine, List.map_cons, List.sum_cons] at *; rw [ih]
  | swap a b xs =>
    simp only [combine, List.map_cons, List.sum_cons]
    rw [← BitVec.add_assoc, BitVec.add_comm (loop f b.lo b.hi 0), BitVec.add_assoc]
  | trans _ _ h₁ h₂ => exact h₁.trans h₂

def occurrences (i : Nat) : List Slice → Nat
  | [] => 0
  | r :: rs => (if r.lo ≤ i ∧ i < r.hi then 1 else 0) + occurrences i rs

theorem once (i : Nat) (h : covers n rs = true) :
    occurrences i rs = if i < n then 1 else 0 := by
  induction rs generalizing n with
  | nil => simp_all [covers, occurrences]
  | cons r rs ih =>
    simp only [covers, Bool.and_eq_true, decide_eq_true_eq] at h
    rw [occurrences, ih h.2, h.1.1]
    split <;> split <;> split <;> omega

structure Copy where
  dst : Nat
  src : Nat
  size : Nat
  deriving DecidableEq

def writeAt (dst src : Nat) (r : Slice) : Copy :=
  ⟨dst + r.lo, src + r.lo, r.hi - r.lo⟩

def transfer (dst src n : Nat) (rs : List Slice) (actual : List Copy) : Bool :=
  covers n rs && decide (actual = rs.map (writeAt dst src) ∧
    (rs.length ≤ 1 ∨ dst + n ≤ src ∨ src + n ≤ dst))

theorem transfer_safe (ok : transfer dst src n rs actual = true) :
    actual = rs.map (writeAt dst src) ∧
    (∀ i, occurrences i rs = if i < n then 1 else 0) ∧
    (1 < rs.length → ∀ i j, i < n → j < n → dst + i ≠ src + j) := by
  simp only [transfer, Bool.and_eq_true, decide_eq_true_eq] at ok
  exact ⟨ok.2.1, fun i => once i ok.1, by intros; omega⟩

/-- Demand, the explicit floor, and the cap all count extra threads. -/
def target (demand floor cap available : Nat) :=
  min (min demand cap) (max floor available)

def allocation (demand floor cap available actual : Nat) : Bool :=
  actual == target demand floor cap available

theorem bounds (ok : allocation demand floor cap available actual = true) :
    actual ≤ demand ∧ actual ≤ cap ∧ min (min demand cap) floor ≤ actual := by
  simp only [allocation, target, beq_iff_eq] at ok
  omega

/-- Holding a team and admitting it to a batch are different decisions.
    A decrease in demand alone need not retire any thread. -/
def reuse (demand floor cap available live kept published active : Nat) : Bool :=
  let budget := min cap (max floor available)
  let need := target demand floor cap available
  decide (kept = max (min live budget) need ∧ published = need ∧ active ≤ published)

theorem resident (ok : reuse demand floor cap available live kept published active = true) :
    active ≤ published ∧ published ≤ kept ∧ published ≤ demand ∧
    kept ≤ cap ∧ kept ≤ max floor available ∧
    (live ≤ cap → live ≤ max floor available → live ≤ kept) := by
  have proof := of_decide_eq_true ok
  simp only [target] at proof
  omega

end ranges
