import Std
namespace frame_code

def members (m : Nat) := (List.range 9).filter fun i => m.testBit i

def takeBit (m : Nat) := (BitVec.ofNat 64 m).ctz.toNat
def remaining (m : Nat) := m &&& (m - 1)

set_option maxRecDepth 4096 in
set_option maxHeartbeats 3000000 in
theorem maskStep (m : Nat) (nz : 0 < m) (bound : m < 512) :
    remaining m < m ∧ members m = takeBit m :: members (remaining m) := by
  have all : ∀ i : Fin 511,
      let k := i.val + 1
      remaining k < k ∧ members k = takeBit k :: members (remaining k) := by
    decide +kernel
  have h := all ⟨m - 1, by omega⟩
  simp only [Nat.sub_add_cancel nz] at h
  exact h

-- All descriptor offsets are in bytes. The bank carries addresses, not
-- values. The current frame visits its roots before replacing any entry.
inductive Op where
  | slot (bytes : Nat)
  | root (r : Nat)
  | save (r bytes : Nat)
  deriving BEq, ReflBEq, LawfulBEq

def digits (a b c d : Nat) := 8 * (a + 256 * (b + 256 * (c + 256 * d)))

def decode : List Nat → Option (List Op)
  | [] => none
  | op :: tail =>
    if op = 0 then if tail.isEmpty then some [] else none
    else if op < 64 then (decode tail).map (.slot (8 * op) :: ·)
    else if op < 128 then
      match tail with
      | m :: xs =>
        if m % 2 = 1 then
          let slots := (members m).map fun i => Op.slot (8 * (op - 63 + i))
          (decode xs).map (slots ++ ·)
        else none
      | [] => none
    else if op < 160 then
      match tail with
      | [m] =>
        let n := (op - 128) / 2
        let regs := (members (op % 2 * 256 + m)).map Op.root
        let saves := (List.range n).reverse.map fun r => Op.save r (8 * (n - r))
        some (regs ++ saves)
      | _ => none
    else if op = 160 then
      match tail with
      | a :: b :: c :: d :: xs => (decode xs).map (.slot (digits a b c d) :: ·)
      | _ => none
    else if op < 176 then (decode tail).map (.root (op - 161) :: ·)
    else if op < 192 then
      match tail with
      | 160 :: a :: b :: c :: d :: xs =>
        (decode xs).map (.save (op - 176) (digits a b c d) :: ·)
      | k :: xs =>
        if 0 < k ∧ k < 64 then (decode xs).map (.save (op - 176) (8 * k) :: ·)
        else none
      | _ => none
    else (decode tail).map (.save (op % 4) (8 * ((op - 192) / 4 + 1)) :: ·)

-- Carries the address of each saved register through all older frames.
def follow (fp : Nat) (bank : Nat → Nat) : List Op → List Nat × (Nat → Nat)
  | [] => ([], bank)
  | .save r d :: rest => follow fp (fun i => if i = r then fp - d else bank i) rest
  | .slot d :: rest =>
    let (xs, next) := follow fp bank rest
    ((fp - d) :: xs, next)
  | .root r :: rest =>
    let (xs, next) := follow fp bank rest
    (bank r :: xs, next)

def walk (bank : Nat → Nat) : List (Nat × List Op) → List Nat
  | [] => []
  | (fp, ops) :: rest =>
    let (here, next) := follow fp bank ops
    here ++ walk next rest

def accepts (expected : List (Nat × List Op)) (raw : List (List Nat)) (reads : List Nat) : Bool :=
  raw.flatten.all (· < 256) &&
  raw.map decode == expected.map (fun f => some f.2) &&
  reads == walk (fun _ => 0) expected

theorem checked {expected raw reads} (h : accepts expected raw reads) :
    (∀ bs ∈ raw, ∀ b ∈ bs, b < 256) ∧
    raw.map decode = expected.map (fun f => some f.2) ∧
    reads = walk (fun _ => 0) expected := by
  simp [accepts, List.all_eq_true] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

end frame_code
