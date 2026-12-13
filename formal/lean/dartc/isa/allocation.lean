import Std

namespace allocation

-- The call relocation points at BL or the displacement after E8. The
-- register list of the instruction forms is fixed by the target ABI.
structure Form where
  code : List Nat
  pc : Nat

def arm (base fields : Nat) : Form :=
  let x28 := base / 8 * 1024
  let guard := [0xf9400b81 + x28, 0xf9400f82 + x28,
    0x91000023 + (fields + 1) * 8192, 0xeb02007f, 0x54000069]
  -- x0 stays live until the tag store. B.LS skips BL and the branch
  -- over the stores. On a hit only x0..x3 and NZCV can change.
  let commit := [0xf9000b83 + x28, 0xa9007c20] ++
    (if fields = 2 then [0xf900083f] else []) ++ [0xaa0103e0]
  ⟨guard ++ [0x94000000, 0x14000001 + commit.length] ++ commit,
    (guard.length + 1) * 4⟩

def r15 (opcode reg offset : Nat) : List Nat :=
  let mode := 7 + 8 * reg
  [0x49, opcode] ++
    if offset < 128 then [0x40 + mode, offset]
    else [0x80 + mode, offset % 256, offset / 256 % 256,
      offset / 65536 % 256, offset / 16777216 % 256]

def x64 (base fields : Nat) : Form :=
  -- RDI is the argument, RAX the result. RCX holds the proposed end.
  -- JBE skips CALL and JMP. Zero RDX only after the cursor is committed.
  let guard := r15 0x8b 0 (base + 16) ++ [0x48,0x8d,0x48,8*(fields+1)] ++
    r15 0x3b 1 (base + 24) ++ [0x76,7]
  let commit := r15 0x89 1 (base + 16) ++
    [0x48,0x89,0x38,0x48,0x31,0xd2,0x48,0x89,0x50,8] ++
    if fields = 2 then [0x48,0x89,0x50,16] else []
  ⟨guard ++ [0xe8,0,0,0,0,0xeb,commit.length] ++ commit, guard.length + 5⟩

def form (a : Bool) (base fields : Nat) (fast : Bool) : Form :=
  if fast then (if a then arm base fields else x64 base fields)
  else if a then ⟨[0x94000000], 4⟩ else ⟨[0xe8,0,0,0,0], 5⟩

-- Interpret only complete encodings. In particular there is no other
-- instruction before the conditional branch that could mutate the heap.
def site (a : Bool) (base fields : Nat) (fast : Bool)
    (code : List Nat) (pc : Nat) (roots : List Nat) : Bool :=
  let f := form a base fields fast
  decide (base % 8 = 0 ∧ base + 24 < (if a then 32768 else 2^31) ∧
    (fast = true → fields = 1 ∨ fields = 2) ∧
    code = f.code ∧ pc = f.pc ∧ roots = [5,0])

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

theorem site_sound {a base fields fast code pc roots}
    (ok : site a base fields fast code pc roots = true)
    (cursor limit tag : Nat) (mapped : cursor + 24 < 2^64) :
    code = (form a base fields fast).code ∧ pc = (form a base fields fast).pc ∧
    roots = [5,0] ∧
    run fast fields cursor limit tag =
      if fast = true ∧ cursor + (fields + 1) * 8 ≤ limit then
        .give cursor (cursor + (fields + 1) * 8) (tag :: List.replicate fields 0)
      else .call cursor tag := by
  simp only [site, decide_eq_true_eq] at ok
  rcases ok with ⟨_, _, sizes, h, p, r⟩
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
