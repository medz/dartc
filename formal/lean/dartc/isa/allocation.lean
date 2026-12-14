import Std

namespace allocation

-- The call relocation points at BL or the displacement after E8. The
-- register list of the instruction forms is fixed by the target ABI.
structure Form where
  code : List Nat
  pc : Nat

-- The gap runs from the fast continuation to the first miss instruction.
-- It can include other sites, relaxed branches and an unconditional exit.
-- Register zero here denotes a word with no initializer. The caller's
-- move (if any) has not yet changed any source register.
def saved (a : Bool) (r : Nat) : Bool :=
  if a then decide (19 ≤ r ∧ r ≤ 27) else [3,12,13,14,15].contains r

def valid (a : Bool) (alias r : Nat) : Bool :=
  r == 0 || (r != alias && saved a r)

def reg (defaultReg r : Nat) : Nat := if r = 0 then defaultReg else r

def arm (base fields gap x y : Nat) : Form :=
  let x28 := base / 8 * 1024
  let commit := [0xf9000b83 + x28, 0xa9000020 + reg 31 x * 1024] ++
    (if fields = 2 then [0xf9000820 + reg 31 y] else []) ++ [0xaa0103e0]
  let jump := 1 + commit.length + gap / 4
  let hot := [0xf9400b81 + x28, 0xf9400f82 + x28,
    0x91000023 + (fields + 1) * 8192, 0xeb02007f,
    0x54000008 + 32 * jump] ++ commit
  -- B.HI to BL. B after the call goes back to the continuation.
  let stores := (if x = 0 then [] else [0xf9000400 + x]) ++
    (if y = 0 then [] else [0xf9000800 + y])
  ⟨hot ++ [0x94000000] ++ stores ++ [0x14000000 + (2^26 - (gap / 4 + 1 + stores.length))],
    hot.length * 4 + gap + 4⟩

def r15 (opcode reg offset : Nat) : List Nat :=
  let mode := 7 + 8 * reg
  [0x49, opcode] ++
    if offset < 128 then [0x40 + mode, offset]
    else [0x80 + mode, offset % 256, offset / 256 % 256,
      offset / 65536 % 256, offset / 16777216 % 256]

def little (v : Nat) : List Nat :=
  [v % 256, v / 256 % 256, v / 65536 % 256, v / 16777216 % 256]

def write (r field : Nat) : List Nat :=
  [0x48 + 4 * (r / 8), 0x89, 0x40 + 8 * (r % 8), field]

def x64 (base fields gap x y : Nat) : Form :=
  let commit := r15 0x89 1 (base + 16) ++
    [0x48,0x89,0x38,0x48,0x31,0xd2] ++ write (reg 2 x) 8 ++
    if fields = 2 then write (reg 2 y) 16 else []
  let jump := commit.length + gap
  let above := if jump < 128 then [0x77, jump] else [0x0f,0x87] ++ little jump
  let hot := r15 0x8b 0 (base + 16) ++ [0x48,0x8d,0x48,8*(fields+1)] ++
    r15 0x3b 1 (base + 24) ++ above ++ commit
  let stores := (if x = 0 then [] else write x 8) ++ (if y = 0 then [] else write y 16)
  let delta := gap + stores.length
  let back := if delta + 7 ≤ 128 then [0xeb,256-(delta+7)]
    else [0xe9] ++ little (2^32-(delta+10))
  ⟨hot ++ [0xe8,0,0,0,0] ++ stores ++ back, hot.length + gap + 5⟩

def form (a : Bool) (base fields gap x y : Nat) (fast : Bool) : Form :=
  if fast then (if a then arm base fields gap x y else x64 base fields gap x y)
  else if a then ⟨[0x94000000], 4⟩ else ⟨[0xe8,0,0,0,0], 5⟩

-- The guard and both branch distances bind the call relocation to the
-- correct fast path. Each surrounding frame uses a distinct live slot.
def site (a : Bool) (base fields gap root alias x y : Nat) (fast : Bool)
    (code : List Nat) (pc : Nat) (roots : List Nat) : Bool :=
  let f := form a base fields gap x y fast
  decide (base % 8 = 0 ∧ base + 24 < (if a then 32768 else 2^31) ∧
    (if a then gap % 4 = 0 ∧ gap + 20 < 2^20 else gap + 32 < 2^31) ∧
    (fast = true → fields = 1 ∨ fields = 2) ∧
    valid a alias x = true ∧ valid a alias y = true ∧
    (y ≠ 0 → fields = 2) ∧ (fast = false → x = 0 ∧ y = 0) ∧
    code = f.code ∧ pc = f.pc ∧ roots = [root,0])

-- A miss delegates with exactly the old state and tag. A hit describes
-- the complete sequence of newly owned words and the new cursor.
inductive Effect where
  | call (cursor tag : Nat)
  | give (cursor after : Nat) (words : List Nat)

def field (bank : Nat → Nat) (r : Nat) : Nat := if r = 0 then 0 else bank r

def payload (bank : Nat → Nat) (fields tag x y : Nat) : List Nat :=
  if fields = 2 then [tag,field bank x,field bank y] else [tag,field bank x]

def run (fast : Bool) (fields cursor limit tag x y : Nat) (bank : Nat → Nat) : Effect :=
  let next := (cursor + (fields + 1) * 8) % (2^64)
  if fast && next ≤ limit then .give cursor next (payload bank fields tag x y)
  else .call cursor tag

-- The ABI preserves source registers through the call. The only allowed
-- intervening copy writes the alias. Even that register need not agree.
theorem field_saved {a alias r} {before after : Nat → Nat}
    (ok : valid a alias r = true)
    (agree : ∀ j, saved a j = true → j ≠ alias → before j = after j) :
    field before r = field after r := by
  by_cases zero : r = 0
  · simp [field, zero]
  · simp [valid, zero] at ok
    simp [field, zero, agree r ok.2 ok.1]

theorem site_sound {a base fields gap root alias x y fast code pc roots}
    (ok : site a base fields gap root alias x y fast code pc roots = true)
    (cursor limit tag : Nat) (mapped : cursor + 24 < 2^64)
    (before after : Nat → Nat)
    (agree : ∀ j, saved a j = true → j ≠ alias → before j = after j) :
    code = (form a base fields gap x y fast).code ∧
    pc = (form a base fields gap x y fast).pc ∧ roots = [root,0] ∧
    payload before fields tag x y = payload after fields tag x y ∧
    run fast fields cursor limit tag x y before =
      if fast = true ∧ cursor + (fields + 1) * 8 ≤ limit then
        .give cursor (cursor + (fields + 1) * 8) (payload after fields tag x y)
      else .call cursor tag := by
  simp only [site, decide_eq_true_eq] at ok
  rcases ok with ⟨_, _, _, sizes, sx, sy, _, _, h, p, r⟩
  have same : payload before fields tag x y = payload after fields tag x y := by
    simp only [payload, field_saved sx agree, field_saved sy agree]
  refine ⟨h, p, r, same, ?_⟩
  cases fast with
  | false => simp [run]
  | true =>
    have width := sizes rfl
    have hlt : cursor + (fields + 1) * 8 < 2^64 := by omega
    simp [run, Nat.mod_eq_of_lt hlt, same]

theorem fits {fields cursor limit tag first last words x y bank}
    (n : fields = 1 ∨ fields = 2) (mapped : cursor + 24 < 2^64)
    (hit : run true fields cursor limit tag x y bank = .give first last words) :
    first = cursor ∧ first < last ∧ last ≤ limit ∧ last - first = words.length * 8 := by
  have hlt : cursor + (fields + 1) * 8 < 2^64 := by omega
  unfold run at hit
  rw [Nat.mod_eq_of_lt hlt] at hit
  simp only [Bool.true_and, decide_eq_true_eq] at hit
  by_cases h : cursor + (fields + 1) * 8 ≤ limit
  · simp only [h, ↓reduceIte] at hit
    cases hit
    rcases n with rfl | rfl <;> simp [payload] <;> omega
  · simp [h] at hit

-- An array call can absorb the move into X1 or ESI. A new incoming edge
-- makes that argument unknown, even when the previous move looks right.
-- Target zero consumes the ABI length. The other targets encode n + 1.
def arguments (a : Bool) (r n : Nat) : List Nat :=
  if a then [0xd2800060, 0xd2800000 + 32 * n + r]
  else [0xbf, 3, 0, 0, 0, 0xb8 + r] ++ little n

def arraySite (a incoming : Bool) (r n root target pc : Nat)
    (code roots : List Nat) : Bool :=
  let fold := !incoming && r == (if a then 1 else 6) && n < 6
  let args := arguments a r n
  let width := if a then 1 else 5
  let call := if a then [0x94000000] else [0xe8,0,0,0,0]
  decide (target = (if fold then n + 1 else 0) ∧
    code = (if fold then args.take width else args) ++ call ∧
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
