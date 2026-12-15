import Std

namespace allocation

def little (v : Nat) : List Nat :=
  [v % 256, v / 256 % 256, v / 65536 % 256, v / 16777216 % 256]

-- Arguments are X0/X1 or EDI/ESI. The linker supplies the displacement.
def tag (arm : Bool) (n : Nat) : List Nat :=
  if arm then [0xd2800000 + 32 * n] else [0xbf] ++ little n

def argument (arm : Bool) (r v : Nat) : List Nat :=
  if arm then [0xd2800000 + 32 * v + r] else [0xb8 + r] ++ little v

def call (arm : Bool) : List Nat :=
  if arm then [0x94000000] else [0xe8,0,0,0,0]

def size (fields : Nat) := max 2 (fields + 1) * 8

-- Target zero receives the width explicitly. A fixed entry takes only
-- the tag and supplies its width to the common allocator on a miss.
def fixedSite (arm : Bool) (fields root target pc : Nat)
    (code roots : List Nat) : Bool :=
  let n := size fields
  let tail := if n ≤ 64 then [] else argument arm (if arm then 1 else 6) n
  decide (target = (if n ≤ 64 then n else 0) ∧
    code = tag arm (fields + 4) ++ tail ++ call arm ∧
    pc = code.length * (if arm then 4 else 1) ∧ roots = [root,0])

theorem fixedSite_sound {arm fields root target pc code roots}
    (ok : fixedSite arm fields root target pc code roots = true) :
    (if target = 0 then size fields else target) = size fields ∧
    (target ≠ 0 → target ≤ 64) ∧
    pc = (if arm then if target = 0 then 12 else 8 else if target = 0 then 15 else 10) ∧
    roots = [root,0] := by
  simp only [fixedSite, decide_eq_true_eq] at ok
  obtain ⟨rfl, rfl, rfl, rfl⟩ := ok
  have pos : size fields ≠ 0 := by unfold size; omega
  cases arm <;> by_cases small : size fields ≤ 64 <;>
    simp [small, pos, tag, argument, little, call]

-- An array call can absorb the move into X1 or ESI. A new incoming edge
-- makes that argument unknown, even when the previous move looks right.
-- Target zero consumes the ABI length. The other targets encode n + 1.
def arraySite (a incoming : Bool) (r n root target pc : Nat)
    (code roots : List Nat) : Bool :=
  let fold := !incoming && r == (if a then 1 else 6) && n < 6
  let args := tag a 3 ++ argument a r n
  let width := if a then 1 else 5
  decide (target = (if fold then n + 1 else 0) ∧
    code = (if fold then args.take width else args) ++ call a ∧
    pc = code.length * (if a then 4 else 1) ∧ roots = [root,0])

theorem arraySite_sound {a incoming r n root target pc code roots}
    (ok : arraySite a incoming r n root target pc code roots = true)
    (actual : Nat)
    (reaches : incoming = false → r = (if a then 1 else 6) → actual = n) :
    (if target = 0 then actual else target - 1) = actual ∧
    (target ≠ 0 → incoming = false ∧ actual < 6) ∧
    pc = code.length * (if a then 4 else 1) ∧ roots = [root,0] := by
  simp only [arraySite, decide_eq_true_eq, Bool.and_eq_true, Bool.not_eq_true',
    beq_iff_eq] at ok
  obtain ⟨dst, _, rfl, rfl⟩ := ok
  by_cases h : (incoming = false ∧ r = (if a then 1 else 6)) ∧ n < 6
  · simp only [h] at dst
    simp [dst, reaches h.1.1 h.1.2, h.1.1, h.2]
  · simp only [h, ↓reduceIte] at dst
    simp [dst]

end allocation
