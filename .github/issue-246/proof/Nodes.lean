import Std.Tactic

-- A region contains a whole number of three-word nodes. The argument is
-- a nonnegative count. On shortage both controls return -1 and the caller
-- discards all private storage. They may have touched different prefixes.
def fits : Nat → Nat → Bool
  | _, 0 => true
  | 0, _ + 1 => false
  | cap + 1, n + 1 => fits cap n

theorem perNode (cap n : Nat) : fits cap n = true ↔ n ≤ cap := by
  induction n generalizing cap with
  | zero => simp [fits]
  | succ n ih =>
    cases cap with
    | zero => simp [fits]
    | succ cap => simp [fits, ih]

-- end-start is an in-range byte distance. After a shift by three its
-- word count is less than 2^61. Both assembly controls use the first
-- comparison to bound the second, which triples the requested count.
theorem safeTriple (n words : Nat) (a : words < 2^61) (b : n ≤ words) :
    n + 2*n < 2^64 := by omega

theorem rangeCheck (cap n : Nat) (a : 24 * cap < 2^64) :
    (n ≤ (24 * cap)/8 ∧ (n + 2*n)%2^64 ≤ (24 * cap)/8) ↔
    fits cap n = true := by
  rw [perNode]
  constructor
  · rintro ⟨b,c⟩
    rw [Nat.mod_eq_of_lt (safeTriple n ((24*cap)/8) (by omega) b)] at c
    omega
  · intro h
    rw [Nat.mod_eq_of_lt (show n + 2*n < 2^64 by omega)]
    omega

-- With the initial check removed, multiplication can wrap to two words
-- and accept a request that cannot fit even on an empty machine.
#guard (3 * (2^64 / 3 + 1) : Nat) % 2^64 == 2
#guard (2^64 / 3 + 1 : Nat) > 3
#guard fits 2 2 && !(fits 2 3)

-- Newest first. The next link is the previously constructed list.
def values : Nat → List Nat
  | 0 => []
  | n+1 => (n+1) :: values n

theorem triangle (n : Nat) : 2*(values n).sum = n*(n+1) := by
  induction n with
  | zero => rfl
  | succ n ih =>
    rw [values, List.sum_cons, Nat.mul_add, ih]
    grind

def varying : Nat → Nat
  | 0 => 0
  | n+1 => varying n + (values n).sum

theorem sums (n : Nat) : 6*varying n = n*(n+1)*(n-1) := by
  induction n with
  | zero => rfl
  | succ n ih =>
    rw [varying,Nat.mul_add,ih,Nat.add_sub_cancel]
    have h : 6*(values n).sum = 3*(n*(n+1)) := by
      rw [← triangle n, ← Nat.mul_assoc]
    rw [h]
    cases n <;> grind

example : varying 2000 = 1333333000 := by
  have h := sums 2000
  omega

#guard 16 * 1333333000 == 21333328000
#guard 40000 * (1000 * 1001 / 2 : Nat) == 20020000000
#guard 8 * (1333333000 + 100*101/2 + 101*102/2 : Nat) == 10666745608
