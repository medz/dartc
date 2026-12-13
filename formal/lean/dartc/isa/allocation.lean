import Std

namespace allocation

-- The call relocation points at BL or the displacement after E8. The
-- register list of the instruction forms is fixed by the target ABI.
structure Form where
  code : List Nat
  pc : Nat

-- The gap runs from the fast continuation to the first miss instruction.
-- It can include other sites, relaxed branches and an unconditional exit.
def arm (base fields gap : Nat) : Form :=
  let x28 := base / 8 * 1024
  let commit := [0xf9000b83 + x28, 0xa9007c20] ++
    (if fields = 2 then [0xf900083f] else []) ++ [0xaa0103e0]
  let jump := 1 + commit.length + gap / 4
  let hot := [0xf9400b81 + x28, 0xf9400f82 + x28,
    0x91000023 + (fields + 1) * 8192, 0xeb02007f,
    0x54000008 + 32 * jump] ++ commit
  -- B.HI to BL. B after the call goes back to the continuation.
  ⟨hot ++ [0x94000000, 0x14000000 + (2^26 - (gap / 4 + 1))],
    hot.length * 4 + gap + 4⟩

def r15 (opcode reg offset : Nat) : List Nat :=
  let mode := 7 + 8 * reg
  [0x49, opcode] ++
    if offset < 128 then [0x40 + mode, offset]
    else [0x80 + mode, offset % 256, offset / 256 % 256,
      offset / 65536 % 256, offset / 16777216 % 256]

def little (v : Nat) : List Nat :=
  [v % 256, v / 256 % 256, v / 65536 % 256, v / 16777216 % 256]

def x64 (base fields gap : Nat) : Form :=
  let commit := r15 0x89 1 (base + 16) ++
    [0x48,0x89,0x38,0x48,0x31,0xd2,0x48,0x89,0x50,8] ++
    if fields = 2 then [0x48,0x89,0x50,16] else []
  let jump := commit.length + gap
  let above := if jump < 128 then [0x77, jump] else [0x0f,0x87] ++ little jump
  let hot := r15 0x8b 0 (base + 16) ++ [0x48,0x8d,0x48,8*(fields+1)] ++
    r15 0x3b 1 (base + 24) ++ above ++ commit
  let back := if gap + 7 ≤ 128 then [0xeb,256-(gap+7)]
    else [0xe9] ++ little (2^32-(gap+10))
  ⟨hot ++ [0xe8,0,0,0,0] ++ back, hot.length + gap + 5⟩

def form (a : Bool) (base fields gap : Nat) (fast : Bool) : Form :=
  if fast then (if a then arm base fields gap else x64 base fields gap)
  else if a then ⟨[0x94000000], 4⟩ else ⟨[0xe8,0,0,0,0], 5⟩

-- The guard and both branch distances bind the call relocation to the
-- correct fast path. Each surrounding frame uses a distinct live slot.
def site (a : Bool) (base fields gap root : Nat) (fast : Bool)
    (code : List Nat) (pc : Nat) (roots : List Nat) : Bool :=
  let f := form a base fields gap fast
  decide (base % 8 = 0 ∧ base + 24 < (if a then 32768 else 2^31) ∧
    (if a then gap % 4 = 0 ∧ gap + 20 < 2^20 else gap + 32 < 2^31) ∧
    (fast = true → fields = 1 ∨ fields = 2) ∧
    code = f.code ∧ pc = f.pc ∧ roots = [root,0])

-- A miss delegates with exactly the old state and tag. A hit describes
-- the complete sequence of newly owned words and the new cursor.
inductive Effect where
  | call (cursor tag : Nat)
  | give (cursor after : Nat) (words : List Nat)

def run (fast : Bool) (fields cursor limit tag : Nat) : Effect :=
  let next := (cursor + (fields + 1) * 8) % (2^64)
  if fast && next ≤ limit then
    .give cursor next (if fields = 2 then [tag,0,0] else [tag,0])
  else .call cursor tag

theorem site_sound {a base fields gap root fast code pc roots}
    (ok : site a base fields gap root fast code pc roots = true)
    (cursor limit tag : Nat) (mapped : cursor + 24 < 2^64) :
    code = (form a base fields gap fast).code ∧ pc = (form a base fields gap fast).pc ∧
    roots = [root,0] ∧
    run fast fields cursor limit tag =
      if fast = true ∧ cursor + (fields + 1) * 8 ≤ limit then
        .give cursor (cursor + (fields + 1) * 8) (tag :: List.replicate fields 0)
      else .call cursor tag := by
  simp only [site, decide_eq_true_eq] at ok
  rcases ok with ⟨_, _, _, sizes, h, p, r⟩
  refine ⟨h, p, r, ?_⟩
  cases fast with
  | false => simp [run]
  | true =>
    have width := sizes rfl
    have hlt : cursor + (fields + 1) * 8 < 2^64 := by omega
    unfold run
    rw [Nat.mod_eq_of_lt hlt]
    rcases width with h1 | h2
    · simp [h1]
    · simp [h2]

theorem fits {fields cursor limit tag first last words}
    (n : fields = 1 ∨ fields = 2) (mapped : cursor + 24 < 2^64)
    (hit : run true fields cursor limit tag = .give first last words) :
    first = cursor ∧ first < last ∧ last ≤ limit ∧ last - first = words.length * 8 := by
  have hlt : cursor + (fields + 1) * 8 < 2^64 := by omega
  unfold run at hit
  rw [Nat.mod_eq_of_lt hlt] at hit
  simp only [Bool.true_and, decide_eq_true_eq] at hit
  by_cases h : cursor + (fields + 1) * 8 ≤ limit
  · simp only [h, ↓reduceIte] at hit
    cases hit
    rcases n with rfl | rfl <;> simp <;> omega
  · simp [h] at hit

end allocation
