import Std

namespace frame_index

def unit (arm : Bool) : Nat := if arm then 4 else 1
def span (arm : Bool) : Nat := 128 / unit arm

-- The low part of a terminal byte is the PC distance, and its high
-- part completes the XOR of two plan offsets.
def scan (arm : Bool) (pc atPC prev acc : Nat) : List Nat → Option Nat
  | [] => none
  | b :: bs =>
    if b < 128 then
      let next := atPC + b % span arm
      let atKey := prev ^^^ (acc * unit arm + b / span arm)
      if b ≠ span arm - 1 ∧ pc = next then some atKey
      else scan arm pc next atKey 0 bs
    else scan arm pc atPC prev (acc * 128 + (b - 128)) bs

def digits (n : Nat) : List Nat :=
  if n = 0 then [] else digits (n / 128) ++ [128 + n % 128]
termination_by n

theorem readDigits (arm : Bool) (pc atPC prev n : Nat) (bs : List Nat) :
    scan arm pc atPC prev 0 (digits n ++ bs) = scan arm pc atPC prev n bs := by
  rw [digits]
  split
  · subst n
    rfl
  · rw [List.append_assoc, readDigits arm pc atPC prev (n / 128)]
    simp only [List.cons_append, List.nil_append, scan, show ¬128 + n % 128 < 128 by omega,
      ↓reduceIte]
    rw [show n / 128 * 128 + (128 + n % 128 - 128) = n by omega]
termination_by n

theorem skip (arm : Bool) (pc atPC prev n : Nat) (bs : List Nat) :
    scan arm pc atPC prev 0 (List.replicate n (span arm - 1) ++ bs) =
    scan arm pc (atPC + n * (span arm - 1)) prev 0 bs := by
  induction n generalizing atPC with
  | zero => simp
  | succ n ih =>
    rw [List.replicate_succ, List.cons_append, scan]
    have h : span arm - 1 < span arm := by cases arm <;> decide
    have lr : span arm - 1 < 128 := by cases arm <;> decide
    simp only [lr, ↓reduceIte, ne_eq, not_true_eq_false, false_and,
      Nat.mod_eq_of_lt h, Nat.div_eq_of_lt h, Nat.zero_mul, Nat.add_zero, Nat.xor_zero, ih]
    rw [Nat.succ_mul, Nat.add_right_comm, Nat.add_assoc]

def record (arm : Bool) (gap prev offset : Nat) : List Nat :=
  let r := span arm
  let change := prev ^^^ offset
  List.replicate (gap / (r-1)) (r-1) ++
    (digits (change / unit arm) ++ [gap % (r-1) + change % unit arm * r])

theorem readRecord (arm : Bool) (pc atPC gap prev offset : Nat) (bs : List Nat) :
    scan arm pc atPC prev 0 (record arm gap prev offset ++ bs) =
    if pc = atPC + gap then some offset else scan arm pc (atPC + gap) offset 0 bs := by
  unfold record
  dsimp only
  rw [List.append_assoc, skip, List.append_assoc, readDigits, List.cons_append, List.nil_append, scan]
  let u := unit arm
  let r := span arm
  let change := prev ^^^ offset
  let last := gap % (r-1) + change % u * r
  have h : last < 128 ∧ last ≠ r-1 ∧
      atPC + gap / (r-1) * (r-1) + last % r = atPC + gap ∧
      change / u * u + last / r = change := by
    cases arm <;> simp [last,r,u,span,unit] <;> omega
  dsimp only [last, r, u, change] at h
  have different := h.2.1
  unfold Ne at different
  simp only [h.1, ↓reduceIte, ne_eq, different, not_false_eq_true, h.2.2.1, h.2.2.2, true_and,
    ← Nat.xor_assoc, Nat.xor_self, Nat.zero_xor]

abbrev Site := Nat × Nat

def encode (arm : Bool) (atPC prev : Nat) : List Site → List Nat
  | [] => []
  | (pc, offset) :: tail => record arm (pc - atPC) prev offset ++ encode arm pc offset tail

def ordered (atPC : Nat) : List Site → Prop
  | [] => True
  | (pc, _) :: tail => atPC ≤ pc ∧ ordered pc tail

-- First matching call wins. The same plan can belong to many calls.
theorem lookup (arm : Bool) (pc atPC prev : Nat) (sites : List Site) (h : ordered atPC sites) :
    scan arm pc atPC prev 0 (encode arm atPC prev sites) = sites.lookup pc := by
  induction sites generalizing atPC prev with
  | nil => rfl
  | cons s tail ih =>
    obtain ⟨p, offset⟩ := s
    obtain ⟨le, rest⟩ := h
    rw [encode, readRecord, Nat.add_sub_of_le le, ih p offset rest]
    rw [List.lookup]
    cases equal : pc == p
    · simp [show pc ≠ p from by simpa using equal]
    · simp [show pc = p from by simpa using equal]

-- The final directory entry points past the last key, to the plans.
-- Empty slices repeat the next start and cannot consume another slice.
def starts (pos : Nat) : List (List Nat) → List Nat
  | [] => [pos]
  | bs :: tail => pos :: starts (pos + bs.length) tail

def answer (width origin : Nat) (rows : List (List Site)) (pc : Nat) : Nat :=
  match rows[pc / width]?.bind (List.lookup (pc % width)) with
  | none => 0
  | some off => origin + off

def accepts (arm : Bool) (rows : List (List Site)) (directory bytes : List Nat)
    (probes : List Site) : Bool :=
  let parts := rows.map (encode arm 0 0)
  let base := 4 * (rows.length + 2)
  directory == rows.length :: starts base parts &&
    bytes == parts.flatten &&
    probes.all fun q => q.2 == answer (2048 / unit arm) (base + bytes.length) rows q.1

theorem checked {arm rows directory bytes probes}
    (h : accepts arm rows directory bytes probes = true) :
    directory = rows.length :: starts (4 * (rows.length + 2)) (rows.map (encode arm 0 0)) ∧
    bytes = (rows.map (encode arm 0 0)).flatten ∧
    ∀ pc result, (pc, result) ∈ probes →
      result = answer (2048 / unit arm) (4 * (rows.length + 2) + bytes.length) rows pc := by
  simp [accepts, List.all_eq_true] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

end frame_index
