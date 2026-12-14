import Std

namespace frame_index

-- One slice begins at PC zero in instruction units. The scan consumes
-- exactly one byte per step, even in an empty interval between calls.
def scan (pc atPC prev acc : Nat) : List Nat → Option Nat
  | [] => none
  | b :: bs =>
    if b < 128 then
      if b ≠ 127 ∧ pc = atPC + b then some (prev ^^^ acc)
      else scan pc (atPC + b) (prev ^^^ acc) 0 bs
    else scan pc atPC prev (acc * 128 + (b - 128)) bs

def digits (n : Nat) : List Nat :=
  if n = 0 then [] else digits (n / 128) ++ [128 + n % 128]
termination_by n

theorem readDigits (pc atPC prev n : Nat) (bs : List Nat) :
    scan pc atPC prev 0 (digits n ++ bs) = scan pc atPC prev n bs := by
  rw [digits]
  split
  · subst n
    rfl
  · rw [List.append_assoc, readDigits pc atPC prev (n / 128)]
    simp only [List.cons_append, List.nil_append, scan, show ¬128 + n % 128 < 128 by omega,
      ↓reduceIte]
    rw [show n / 128 * 128 + (128 + n % 128 - 128) = n by omega]
termination_by n

theorem skip (pc atPC prev n : Nat) (bs : List Nat) :
    scan pc atPC prev 0 (List.replicate n 127 ++ bs) =
    scan pc (atPC + n * 127) prev 0 bs := by
  induction n generalizing atPC with
  | zero => simp
  | succ n ih =>
    rw [List.replicate_succ, List.cons_append, scan]
    simp only [show 127 < (128 : Nat) by decide, ↓reduceIte, ne_eq, not_true_eq_false,
      false_and, Nat.xor_zero, ih]
    congr 1
    omega

def record (gap prev offset : Nat) : List Nat :=
  List.replicate (gap / 127) 127 ++ (digits (prev ^^^ offset) ++ [gap % 127])

theorem readRecord (pc atPC gap prev offset : Nat) (bs : List Nat) :
    scan pc atPC prev 0 (record gap prev offset ++ bs) =
    if pc = atPC + gap then some offset else scan pc (atPC + gap) offset 0 bs := by
  rw [record, List.append_assoc, skip, List.append_assoc, readDigits]
  simp only [List.cons_append, List.nil_append, scan, show gap % 127 < 128 by omega,
    ne_eq, show ¬gap % 127 = 127 by omega, not_false_eq_true, true_and, ↓reduceIte,
    ← Nat.xor_assoc, Nat.xor_self, Nat.zero_xor,
    show atPC + gap / 127 * 127 + gap % 127 = atPC + gap by omega]

abbrev Site := Nat × Nat

def encode (atPC prev : Nat) : List Site → List Nat
  | [] => []
  | (pc, offset) :: tail => record (pc - atPC) prev offset ++ encode pc offset tail

def ordered (atPC : Nat) : List Site → Prop
  | [] => True
  | (pc, _) :: tail => atPC ≤ pc ∧ ordered pc tail

-- First matching call wins. The same plan can belong to many calls.
theorem lookup (pc atPC prev : Nat) (sites : List Site) (h : ordered atPC sites) :
    scan pc atPC prev 0 (encode atPC prev sites) = sites.lookup pc := by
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

def accepts (width : Nat) (rows : List (List Site)) (directory bytes : List Nat)
    (probes : List Site) : Bool :=
  let parts := rows.map (encode 0 0)
  let base := 4 * (rows.length + 2)
  directory == rows.length :: starts base parts &&
    bytes == parts.flatten &&
    probes.all fun q => q.2 == answer width (base + bytes.length) rows q.1

theorem checked {width rows directory bytes probes}
    (h : accepts width rows directory bytes probes = true) :
    directory = rows.length :: starts (4 * (rows.length + 2)) (rows.map (encode 0 0)) ∧
    bytes = (rows.map (encode 0 0)).flatten ∧
    ∀ pc result, (pc, result) ∈ probes →
      result = answer width (4 * (rows.length + 2) + bytes.length) rows pc := by
  simp [accepts, List.all_eq_true] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

end frame_index
