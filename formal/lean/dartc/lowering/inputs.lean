import dartc.optimize.grants

/- A program is a list of verified MIR bodies. Numbers name functions by
   position. Calls outside the list have no bodies in this graph.
   Reconstruct all producers before consulting the proposed constant. -/
namespace inputs
open mir

abbrev Key := Nat × Nat
inductive Source where
  | unknown
  | literal (value : Word)
  | fromKey (key : Key)
  deriving DecidableEq

abbrev Graph := List (Key × Source)

def params (program : List Fn) (owner : Nat) : List Nat :=
  match program[owner]? with
  | some (entry :: _) => entry.params
  | _ => []

def free (program : List Fn) (owner : Nat) : Graph :=
  (params program owner).map fun v => ((owner, v), .unknown)

def pass (i j : Nat) (formals actuals : List Nat) : Graph :=
  (formals.zip actuals).map fun (p, a) => ((j,p), .fromKey (i,a))

def edges (i : Nat) (f : Fn) (t : End) : Graph :=
  let edge := fun b args =>
    match find f b with
    | some dest => pass i i dest.params args
    | none => []
  match t with
  | .jump b args => edge b args
  | .branch _ b xs c ys => edge b xs ++ edge c ys
  | .ret _ => []

def producer (p : List Fn) (i : Nat) (d : Nat × Op) : Graph :=
  let v := (i,d.1)
  match d.2 with
  | .lit bits => [(v, .literal bits)]
  | .other 0 (target :: args) =>
    (v, .unknown) :: pass i target (params p target) args
  | .other 1 [target] => (v, .unknown) :: free p target
  | _ => [(v, .unknown)]

def graph (p : List Fn) (roots : List Nat) : Graph :=
  roots.flatMap (free p) ++ p.zipIdx.flatMap fun (f,i) =>
    f.flatMap fun b => b.defs.flatMap (producer p i) ++ edges i f b.term

/-- A particular arrival at an SSA value. Both arms of every branch are
    possible and a nonliteral definition or external argument is arbitrary. -/
inductive Arrives (g : Graph) : Key → Word → Prop where
  | any {k w} : (k, .unknown) ∈ g → Arrives g k w
  | lit {k w} : (k, .literal w) ∈ g → Arrives g k w
  | pass {a b w} : (b, .fromKey a) ∈ g → Arrives g a w → Arrives g b w

def accepts (g : Graph) (k : Key) (seen : List Key) (n : Word) : Bool :=
  decide (k ∈ seen ∧ (∃ i ∈ seen, (i, .literal n) ∈ g) ∧
    ∀ d ∈ g, d.1 ∈ seen → (d.2 = .literal n ∨ ∃ prior ∈ seen, d.2 = .fromKey prior))

theorem accepts_sound {g k seen n w} (ok : accepts g k seen n = true)
    (arrival : Arrives g k w) : w = n := by
  obtain ⟨inSet, _, closed⟩ := of_decide_eq_true ok
  clear ok
  induction arrival with
  | any h => simpa using closed _ h inSet
  | lit h => simpa using closed _ h inSet
  | pass h _ ih =>
    apply ih
    simpa using closed _ h inSet

def verifies (program : List Fn) (roots : List Nat) (k : Key)
    (seen : List Key) (n : Word) : Bool :=
  program.all (fun f => arities f && decide (defined f).Nodup) &&
  accepts (graph program roots) k seen n

theorem verifies_sound {p r k seen n w} (ok : verifies p r k seen n = true)
    (arrival : Arrives (graph p r) k w) : w = n := by
  exact accepts_sound (Bool.and_eq_true_iff.mp ok).2 arrival

def conserves (n width : Nat) (sizes : List Nat) : Bool :=
  decide (sizes.sum = n * width ∧ 0 < width ∧
    ∀ s ∈ sizes, 0 < s ∧ s ≤ 65536 ∧ s % width = 0)

theorem conserves_sound {n width sizes} (ok : conserves n width sizes = true) :
    (sizes.map (· / width)).sum = n := by
  obtain ⟨total, pos, full⟩ := of_decide_eq_true ok
  clear ok
  have whole : (sizes.map (· / width)).sum * width = sizes.sum := by
    clear total
    induction sizes with
    | nil => simp
    | cons a rest ih =>
      rw [List.map_cons, List.sum_cons, Nat.add_mul, Nat.mul_comm (a / width)]
      have ha := Nat.mod_add_div a width
      rw [(full a (by simp)).2.2, Nat.zero_add] at ha
      rw [ha, ih (fun s h => full s (by simp [h])), List.sum_cons]
  exact Nat.eq_of_mul_eq_mul_right pos (whole.trans total)

-- A grant fits without rounding. For a paired fill the last pair ends
-- exactly at n, so there can be no write to the next object.
def fits (n width : Nat) (paired : Bool) (grants : List Nat) : Bool :=
  decide (0 < n ∧ 16 ≤ width ∧ n * width ≤ 65536 ∧
    (paired = true → n % 2 = 0) ∧ grants = [n * width])

theorem fits_sound {n width paired grants} (ok : fits n width paired grants = true) :
    0 < n ∧ grants = [n * width] ∧ n * width ≤ 65536 ∧
    (paired = true → ∀ i, i % 2 = 0 → i < n →
      (i + 2) * width ≤ n * width) := by
  obtain ⟨pos, _, bound, even, rfl⟩ := of_decide_eq_true ok
  refine ⟨pos, rfl, bound, ?_⟩
  intro pair i aligned lt
  have := even pair
  exact Nat.mul_le_mul_right width (by omega)

-- Follow moves from the return register and a preserved register until
-- the link store. The intervening instructions may write neither operand.
def armStore (base offset : Nat) : List (List Nat) → Bool
  | [w] :: rest =>
    if w / 0x400000 = 0xa9000000 / 0x400000 then
      (w % 1024 == base * 32 && w / 32768 % 128 * 8 == offset) ||
      armStore base offset rest
    else
      (w / 0x1000000 == 0x91 || w / 0x800000 == 0xd2800000 / 0x800000) &&
        w % 32 != 0 && w % 32 != base && armStore base offset rest
  | _ => false

def xStore (base offset : Nat) : List (List Nat) → Bool
  | [0x48, 0x89, mode, disp] :: rest =>
    (mode == 0x40 + base && disp == offset) ||
      (mode < 0xc0 && xStore base offset rest)
  | (rex :: op :: mode :: _) :: rest =>
    -- LEA into a high register, or a store to memory.
    (rex == 0x4c || rex == 0x4d) && mode < 0xc0 && (op == 0x8d || op == 0x89) &&
       xStore base offset rest ||
    (rex == 0x48 && op == 0xc7 && mode < 0xc0 && xStore base offset rest)
  | _ => false

def restored (arm : Bool) (offset r : Nat) : List (List Nat) → Bool
  | [save] :: [move] :: rest =>
    let base := save % 32
    arm && base != 0 && base < 31 && save == 0xaa0003e0 + base &&
      move == 0xaa0003e0 + 65536 * r && armStore base offset rest
  | [0x48, 0x89, save] :: [rex, 0x89, move] :: rest =>
    !arm && 0xc0 < save && save < 0xc8 && rex == (if r < 8 then 0x48 else 0x4c) &&
      move == 0xc0 + 8 * (r % 8) && xStore (save % 8) offset rest
  | _ => false

def keepsTail (n width offset : Nat) (arm : Bool) (resume : List (List Nat))
    (regs slots : List Nat) : Bool :=
  if n * width ≤ 65536 then decide (regs = [] ∧ slots = [])
  else decide (slots = [] ∧ ∃ p ∈ (grants.bank arm).zipIdx,
          regs = [p.2] ∧ restored arm offset p.1 resume = true)

theorem keepsTail_sound {n width offset arm resume regs slots}
    (ok : keepsTail n width offset arm resume regs slots = true)
    (many : 65536 < n * width) :
    ∃ r i, (r,i) ∈ (grants.bank arm).zipIdx ∧ regs = [i] ∧
      slots = [] ∧ restored arm offset r resume = true := by
  simp only [keepsTail, Nat.not_le.mpr many, ↓reduceIte] at ok
  obtain ⟨slots, ⟨r,i⟩,mem,one,whereAt⟩ := of_decide_eq_true ok
  exact ⟨r, i, mem, one, slots, whereAt⟩

end inputs
