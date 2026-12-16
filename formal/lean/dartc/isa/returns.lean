import Std

namespace native_returns

-- Saved words occupy the lower end of a large AArch64 frame. System V
-- pushes them below rbp before reserving the locals. All addresses here
-- are positive byte distances below the frame record.
def space (n localBytes : Nat) := ((8*n + localBytes + 15) / 16) * 16

def address (arm : Bool) (frame i : Nat) :=
  if arm then frame - 8*i else 8*(i+1)

theorem bounds (arm : Bool) {i n : Nat} (h : i < n) (bytes : Nat) :
    8 ≤ address arm (space n bytes) i ∧
    address arm (space n bytes) i ≤ space n bytes ∧
    address arm (space n bytes) i % 8 = 0 ∧
    space n bytes % 16 = 0 := by
  cases arm <;> simp [address, space] <;> omega

theorem different (arm : Bool) {i j n : Nat} (h : i < j) (hj : j < n) (bytes : Nat) :
    address arm (space n bytes) i ≠ address arm (space n bytes) j := by
  cases arm <;> simp [address, space] <;> omega

-- Divide the rest of the adjustment into guard-page-sized steps.
def steps (bytes : Nat) :=
  List.replicate (bytes / 4096) 4096 ++
    if bytes % 4096 = 0 then [] else [bytes % 4096]

theorem probes (bytes : Nat) :
    (steps bytes).sum = bytes ∧ ∀ d ∈ steps bytes, 0 < d ∧ d ≤ 4096 := by
  unfold steps
  split <;> simp <;> grind

def le32 (n : Nat) := [n % 256, n / 256 % 256, n / 65536 % 256, n / 16777216 % 256]

def xreg (op r : Nat) :=
  (if r ≥ 8 then [0x41] else []) ++ [op + r % 8]

def xenter (rs : List Nat) (frame : Nat) :=
  let n := frame - rs.length * 8
  [0x55,0x48,0x89,0xe5] ++ rs.flatMap (xreg 0x50) ++
    if n = 8 then [0x50] else (steps n).flatMap fun d =>
      (if d ≤ 127 then [0x48,0x83,0xec,d] else [0x48,0x81,0xec] ++ le32 d) ++
      if frame > 4096 then [0x48,0x89,0x04,0x24] else []

def xleave (rs : List Nat) (frame : Nat) :=
  if rs.length = 1 then [0x48,0x8b,0x5d,0xf8,0xc9,0xc3]
  else
    let n := rs.length * 8
    (if n = frame then [] else if frame = n + 8 then [0x41,0x5b]
     else [0x48,0x8d,0x65,256-n]) ++
      rs.reverse.flatMap (xreg 0x58) ++ [0x5d,0xc3]

-- PUSH RAX writes the last word, below every save. POP R11 may
-- discard any contents there, including a local last used at exit.
theorem singleWord {n bytes : Nat} (h : space n bytes - n * 8 = 8)
    (regs : Nat → BitVec 64) (word : BitVec 64) :
    space n bytes = n * 8 + 8 ∧ bytes ≤ 8 ∧
    (∀ i < n, address false (space n bytes) i + 8 ≤ space n bytes) ∧
    ∀ r ≠ 11, (if r = 11 then word else regs r) = regs r := by
  unfold space at *
  simp only [address, Bool.false_eq_true, ↓reduceIte]
  refine ⟨by omega, by omega, by intros; omega, ?_⟩
  intro r hr
  exact ite_eq_right hr

-- The saved bank in this fixture consists of consecutive integer
-- registers starting at x19. A final odd register needs a single access.
def armMoves (n : Nat) (load : Bool) :=
  (List.range ((n+1)/2)).map fun i =>
    let k := 2*i
    let op := if load then 0x400000 else 0
    if k+1 < n then 0xa90003e0 + op + k*32768 + (20+k)*1024 + (19+k)
    else 0xf90003e0 + op + k*1024 + (19+k)

def aenter (n frame : Nat) :=
  [0xa9bf7bfd, 0x910003fd] ++ ((steps frame).flatMap fun d =>
    [if d = 4096 then 0xd14007ff else 0xd10003ff + d*1024] ++
    if frame > 4096 then [0xf90003ff] else []) ++ armMoves n false

def aleave (n : Nat) :=
  armMoves n true ++ [0x910003bf,0xa8c17bfd,0xd65f03c0]

-- Relative branches use the address of the instruction on ARM64 and
-- the next byte on x64. In the fixture both join an earlier epilogue.
def join (arm : Bool) (pc dest : Nat) : List Nat :=
  if arm then [0x18000000 + dest - pc]
  else if pc + 2 ≤ dest + 128 then [0xeb, dest + 256 - (pc+2)]
  else [0xe9] ++ le32 (dest + 2^32 - (pc+5))

def target (pc : Nat) : List Nat → Nat
  | [w] => pc + w - 0x18000000
  | [_,d] => pc + 2 + d - 256
  | [_,a,b,c,d] => pc + 5 + a + 256*b + 65536*c + 16777216*d - 2^32
  | _ => pc

theorem backward (arm : Bool) (dest pc : Nat) (h : dest < pc) (near : pc < 2^25) :
    target pc (join arm pc dest) = dest := by
  cases arm
  · by_cases h8 : pc + 2 ≤ dest + 128
    · rw [join, ite_eq_right (by decide), ite_eq_left h8]
      change pc + 2 + (dest + 256 - (pc + 2)) - 256 = dest
      omega
    · rw [join, ite_eq_right (by decide), ite_eq_right h8]
      let d := dest + 2^32 - (pc+5)
      change pc + 5 + d % 256 + 256*(d / 256 % 256) + 65536*(d / 65536 % 256) +
        16777216*(d / 16777216 % 256) - 2^32 = dest
      unfold d
      omega
  · change pc + (0x18000000 + dest - pc) - 0x18000000 = dest
    omega

def atCode (code : List Nat) (pc : Nat) (part : List Nat) : Bool :=
  (code.drop pc).take part.length == part

def accepts (arm : Bool) (n bytes dest j k : Nat) (table code : List Nat) : Bool :=
  let size := space n bytes
  let rs := [3,12,13,14].take n
  let start := if arm then aenter n size else xenter rs size
  let finish := if arm then aleave n else xleave rs size
  let one := join arm j dest
  let two := join arm k dest
  decide (1 ≤ n ∧ n ≤ 4 ∧ (arm = true → size ≥ 512)) &&
  decide (k < 2^25 ∧ start.length ≤ dest ∧ dest + finish.length ≤ j ∧
    j + one.length ≤ k ∧ k + two.length = code.length) &&
  table == (List.range n).map (address arm size) &&
  atCode code 0 start && atCode code dest finish &&
  atCode code j one && atCode code k two

theorem verified {arm n bytes dest j k table code}
    (h : accepts arm n bytes dest j k table code) :
    let size := space n bytes
    let rs := [3,12,13,14].take n
    let start := if arm then aenter n size else xenter rs size
    let finish := if arm then aleave n else xleave rs size
    dest < j ∧ j < k ∧ k < 2^25 ∧
    table = (List.range n).map (address arm size) ∧
    code.take start.length = start ∧
    (code.drop dest).take finish.length = finish ∧
    (code.drop j).take (join arm j dest).length = join arm j dest ∧
    (code.drop k).take (join arm k dest).length = join arm k dest := by
  simp [accepts, atCode] at h
  have caps := h.1.1.1.1.1.2
  refine ⟨?_, ?_, caps.1, h.1.1.1.1.2, h.1.1.1.2, h.1.1.2, h.1.2, h.2⟩
  · apply Nat.lt_of_lt_of_le _ caps.2.2.1
    apply Nat.lt_add_of_pos_right
    split
    · simp [aleave]
    · unfold xleave
      split <;> simp <;> omega
  · apply Nat.lt_of_lt_of_le _ caps.2.2.2.1
    apply Nat.lt_add_of_pos_right
    unfold join
    split
    · simp
    · split <;> simp

end native_returns
