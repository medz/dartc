import Std.Tactic

/- Arithmetic for test/parallel/pair.dart. This models the non-negative
   trip counts used in the two native crossover activities. -/
def squares : Nat → Nat
  | 0 => 0
  | n+1 => (n+1)*(n+1) + squares n

theorem numerator (n : Nat) : 6 * squares n = n * (n+1) * (2*n+1) := by
  induction n with
  | zero => rfl
  | succ n ih =>
    rw [squares, Nat.mul_add, ih]
    grind

def formula (n : Nat) := n * (n+1) * (2*n+1) / 6

theorem exactFormula (n : Nat) : formula n = squares n := by
  unfold formula
  rw [← numerator]
  omega

abbrev W := BitVec 64
def words : Nat → W
  | 0 => 0
  | n+1 => BitVec.ofNat 64 (n+1) * BitVec.ofNat 64 (n+1) + words n

theorem wrapped (n : Nat) : words n = BitVec.ofNat 64 (squares n) := by
  induction n with
  | zero => rfl
  | succ n ih =>
    rw [words, ih, squares, ← BitVec.ofNat_mul, ← BitVec.ofNat_add]

def repeatPair (n : Nat) : Nat → W
  | 0 => 0
  | count+1 => words n + words (n+1) + repeatPair n count

theorem agreement (n count : Nat) :
    repeatPair n count =
    BitVec.ofNat 64 ((formula n + formula (n+1)) * count) := by
  induction count with
  | zero => simp [repeatPair]
  | succ count ih =>
    rw [repeatPair, ih, Nat.mul_succ, Nat.add_comm (_*count), BitVec.ofNat_add,
        BitVec.ofNat_add, exactFormula n, exactFormula (n+1), wrapped, wrapped]


-- Separate the two divisions as the assembly kernels do. Restrict the
-- pre-division product and 2*n+1 to the range representable in registers.
def divided (n : Nat) : Nat :=
  let a := n * (n+1) / 2
  let b := 2*n+1
  if a % 3 = 0 then (a / 3)*b else a*(b / 3)

def validFactors (n : Nat) : Bool :=
  n * (n+1) < 2^64 && 2*n+1 < 2^64 && divided n == formula n

def pairResult (n count : Nat) : Int :=
  (BitVec.ofNat 64 ((divided n + divided (n+1)) * count)).toInt

#guard [100000,200000,250000,300000].all fun n => validFactors n && validFactors (n+1)
#guard pairResult 100000 160 == (106669866704000160)
#guard pairResult 200000 160 == (853346133408000160)
#guard pairResult 250000 160 == (1666686666760000160)
#guard pairResult 300000 160 == (2880028800112000160)
#guard pairResult 100000 1600 == (1066698667040001600)
#guard pairResult 200000 1600 == (8533461334080001600)
#guard pairResult 250000 1600 == (-1779877406109550016)
#guard pairResult 300000 1600 == (-8093200146299101632)

-- Omitting the second successor and dividing by 6 too early both lose work.
#guard formula 250000 != formula 250001
#guard formula 1 != (1 * 2 / 6) * 3
