import dartc.optimize.blocks

namespace affine
open mir

-- The accumulator can be projected to any low width throughout the
-- recurrence. The signed counter itself still has the full word width.
structure Form (w : Nat) where
  a : BitVec w
  b : BitVec w
  c : BitVec w
  deriving DecidableEq

def Form.atValue (p : Form w) (x i : BitVec w) := p.a * x + p.b * i + p.c

def Form.scale (p : Form w) (k : BitVec w) : Form w :=
  ⟨p.a*k, p.b*k, p.c*k⟩

def Form.add (p q : Form w) : Form w := ⟨p.a+q.a, p.b+q.b, p.c+q.c⟩

def Form.product (p q : Form w) : Option (Form w) :=
  if p.a = 0 ∧ p.b = 0 then some (q.scale p.c)
  else if q.a = 0 ∧ q.b = 0 then some (p.scale q.c) else none

theorem product_sound {p q r : Form w} (ok : p.product q = some r) (x i) :
    r.atValue x i = p.atValue x i * q.atValue x i := by
  unfold Form.product at ok
  split at ok
  · simp only [Option.some.injEq] at ok
    subst r
    simp only [Form.scale, Form.atValue]
    grind
  split at ok
  · simp only [Option.some.injEq] at ok
    subst r
    simp only [Form.scale, Form.atValue]
    grind
  contradiction

-- Composition preserves the counter advance of both segments.
structure Segment (w : Nat) where
  expr : Form w
  size : BitVec w
  deriving DecidableEq

def Segment.apply (p : Segment w) (s : BitVec w × BitVec w) :=
  (p.expr.atValue s.1 s.2, s.2 + p.size)

def join (p q : Segment w) : Segment w :=
  ⟨(p.expr.scale q.expr.a).add ⟨0, q.expr.b, q.expr.c + p.size * q.expr.b⟩,
    p.size + q.size⟩

theorem join_sound (p q : Segment w) (s) :
    (join p q).apply s = q.apply (p.apply s) := by
  simp only [Segment.apply, join, Form.atValue, Form.scale, Form.add]
  apply Prod.ext <;> simp only <;> grind

def serial (p : Segment w) : Nat → (BitVec w × BitVec w) → (BitVec w × BitVec w)
  | 0, s => s
  | n+1, s => p.apply (serial p n s)

theorem serial_add (p : Segment w) (n m : Nat) (s) :
    serial p (n+m) s = serial p m (serial p n s) := by
  induction m with
  | zero => rfl
  | succ _ ih => exact congrArg p.apply ih

-- Check powers from the most significant end. The producer consumes
-- low bits. The quotient is strictly smaller for every nonzero count.
def power (p : Segment w) (n : Nat) : Segment w :=
  if n = 0 then ⟨⟨1,0,0⟩,0⟩
  else
    let half := power p (n/2)
    let twice := join half half
    if n % 2 = 0 then twice else join twice p
termination_by n

theorem power_sound (p : Segment w) (n : Nat) (s) :
    (power p n).apply s = serial p n s := by
  induction n using Nat.strongRecOn generalizing s with
  | ind n ih =>
    rw [power]
    split
    · subst n
      simp [Segment.apply, Form.atValue, serial]
    next hn =>
      have less : n/2 < n := by omega
      have half := ih (n/2) less
      have twice : (join (power p (n/2)) (power p (n/2))).apply s =
          serial p (n/2+n/2) s := by
        rw [join_sound, half, serial_add]
        rw [half]
      dsimp only
      split
      · rw [twice]; congr 1; omega
      · rw [join_sound, twice, ← serial]
        congr 1; omega

inductive Expr where
  | var | index | lit (c : Word)
  | add (x y : Expr) | sub (x y : Expr) | mul (x y : Expr)
  | band (x y : Expr)
  deriving DecidableEq

def Expr.eval (x i : Word) : Expr → Word
  | .var => x
  | .index => i
  | .lit c => c
  | .add l r => l.eval x i + r.eval x i
  | .sub l r => l.eval x i - r.eval x i
  | .mul l r => l.eval x i * r.eval x i
  | .band l r => l.eval x i &&& r.eval x i

def linear (w : Nat) : Expr → Option (Form w)
  | .var => some ⟨1,0,0⟩
  | .index => some ⟨0,1,0⟩
  | .lit c => some ⟨0,0,c.setWidth w⟩
  | .add l r => do return (← linear w l).add (← linear w r)
  | .sub l r => do return (← linear w l).add ((← linear w r).scale (-1))
  | .mul l r => do (← linear w l).product (← linear w r)
  | .band l r => do
    let q ← linear w r
    if q.a = 0 ∧ q.b = 0 ∧ q.c = BitVec.allOnes w then linear w l else none

theorem linear_sound (width : w ≤ 64) (x i : Word) (h : linear w e = some p) :
    (e.eval x i).setWidth w = p.atValue (x.setWidth w) (i.setWidth w) := by
  induction e generalizing p with
  | var | index | lit =>
    simp only [linear, Option.some.injEq] at h
    subst p
    simp [Expr.eval, Form.atValue]
  | add a b ha hb | sub a b ha hb | mul a b ha hb | band a b ha hb =>
    cases l : linear w a with
    | none =>
      cases r : linear w b <;> simp [linear, l, r] at h
    | some u =>
      cases r : linear w b with
      | none => simp [linear, l, r] at h
      | some v =>
        have hu := ha l
        have hv := hb r
        simp [linear, l, r] at h
        first
        | rw [Expr.eval, BitVec.setWidth_add _ _ width, hu, hv]
          subst p
          simp only [Form.atValue, Form.add]
          grind
        | rw [Expr.eval, BitVec.sub_eq_add_neg, BitVec.setWidth_add _ _ width,
            BitVec.setWidth_neg_of_le width, hu, hv]
          subst p
          simp only [Form.atValue, Form.add, Form.scale]
          grind
        | rw [Expr.eval, BitVec.setWidth_mul _ _ width, hu, hv]
          exact (product_sound h _ _).symm
        | rw [Expr.eval, BitVec.setWidth_and, hu, hv]
          simp only [Form.atValue]
          grind [BitVec.and_allOnes]

-- A full word is observable on loop exit. For a narrow computation
-- prove separately that no bit above the mask can survive.
def clean (w : Nat) (e : Expr) : Bool :=
  w == 64 || match e with
  | .lit c => decide (c.toNat < 2^w)
  | .band _ (.lit m) => decide (m.toNat < 2^w)
  | _ => false

theorem clean_sound (h : clean w e = true) (x i : Word) :
    (e.eval x i).toNat < 2^w := by
  simp only [clean, Bool.or_eq_true, beq_iff_eq] at h
  rcases h with rfl | h
  · exact BitVec.isLt _
  split at h
  · exact of_decide_eq_true h
  · rw [Expr.eval, Expr.eval, BitVec.toNat_and]
    exact Nat.lt_of_le_of_lt Nat.and_le_right (of_decide_eq_true h)
  · contradiction

def trips (e : Expr) (x i : Word) : Nat → Word × Word
  | 0 => (x, i)
  | n+1 =>
    let s := trips e x i n
    (e.eval s.1 s.2, s.2 + 1)

def project (w : Nat) (s : Word × Word) := (s.1.setWidth w, s.2.setWidth w)

theorem steps (width : w ≤ 64) (h : linear w e = some p) (x i : Word) (n) :
    project w (trips e x i n) = serial ⟨p,1⟩ n (project w (x,i)) := by
  induction n with
  | zero => rfl
  | succ n ih =>
    rw [serial, ← ih, trips]
    simp only [project, Segment.apply]
    rw [linear_sound width _ _ h, BitVec.setWidth_add _ _ width]
    simp [BitVec.setWidth_ofNat_of_le width]

-- A run to the header. In particular, each transition requires that
-- the signed test is true and evaluates the expression with the old i.
inductive Reaches (stop : Word) (e : Expr) (x i : Word) : Word × Word → Prop
  | zero : Reaches stop e x i (x,i)
  | step : Reaches stop e x i (y,j) → j.slt stop = true →
           Reaches stop e x i (e.eval y j,j+1)

theorem count (stop : Word) (e : Expr) (x i : Word) {n : Nat}
    (below : i.toInt + n ≤ stop.toInt) :
    Reaches stop e x i (trips e x i n) ∧
    (trips e x i n).2.toInt = i.toInt + n := by
  induction n with
  | zero => exact ⟨.zero, by simp [trips]⟩
  | succ n ih =>
    have ⟨run, pos⟩ := ih (by omega)
    have lt : (trips e x i n).2.slt stop = true :=
      BitVec.slt_iff_toInt_lt.mpr (by omega)
    have inc (u v : Word) (h : u.slt v = true) : ¬u.saddOverflow 1 = true := by
      rw [BitVec.saddOverflow_eq]
      bv_decide
    rw [trips]
    constructor
    · exact .step run lt
    · dsimp only
      rw [BitVec.toInt_add_of_not_saddOverflow (inc _ _ lt), pos]
      have one : (1 : Word).toInt = 1 := by decide
      rw [one]; omega

def sameAt (i : BitVec w) (p q : Form w) : Bool :=
  p.a == q.a && p.b * i + p.c == q.b * i + q.c

theorem agree (h : sameAt i p q = true) (x) : p.atValue x i = q.atValue x i := by
  simp only [sameAt, Bool.and_eq_true, beq_iff_eq] at h
  simp only [Form.atValue]
  grind

def accepts (w : Nat) (i stop : Word) (e after : Expr) : Bool :=
  decide (w ≤ 64 ∧ i.toInt < stop.toInt) && clean w e && clean w after &&
  match linear w e, linear w after with
  | some p, some q =>
    sameAt (i.setWidth w) (power ⟨p,1⟩ (stop.toInt-i.toInt).toNat).expr q
  | _, _ => false

theorem accepts_sound (h : accepts w i stop e after = true) (x : Word) :
    Reaches stop e x i (after.eval x i, stop) ∧ stop.slt stop = false := by
  simp only [accepts, Bool.and_eq_true, decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨width, lt⟩, ce⟩, ca⟩, h⟩
  split at h
  next p q hp hq =>
    let n := (stop.toInt - i.toInt).toNat
    have last : i.toInt + n = stop.toInt := by dsimp [n]; omega
    have ⟨reached, pos⟩ := count stop e x i (n := n) (by omega)
    have j := BitVec.toInt_inj.mp (pos.trans last)
    have low := congrArg Prod.fst (steps width hp x i n)
    rw [← power_sound] at low
    change (trips e x i n).1.setWidth w = (power ⟨p,1⟩ n).expr.atValue (x.setWidth w) (i.setWidth w) at low
    rw [agree h, ← linear_sound width x i hq] at low
    have y : (trips e x i n).1.toNat < 2^w := by
      have nz : n ≠ 0 := by dsimp [n]; omega
      cases en : n with
      | zero => exact (nz en).elim
      | succ _ => exact clean_sound ce _ _
    have eq := congrArg BitVec.toNat low
    rw [BitVec.toNat_setWidth, BitVec.toNat_setWidth, Nat.mod_eq_of_lt y,
        Nat.mod_eq_of_lt (clean_sound ca _ _)] at eq
    have pair : trips e x i n = (after.eval x i, stop) := Prod.ext (BitVec.toNat_inj.mp eq) j
    exact ⟨pair ▸ reached, by bv_decide⟩
  · contradiction

-- Decode both sides of the rewrite from block arguments, opcodes and
-- actual use sites. No coefficient or induction variable comes from
-- the producer's affine analysis.
abbrev Terms := List (Nat × Expr)

def term (env : Terms) (op : Op) : Option Expr := do
  match op with
  | .lit k => return .lit k
  | .add l r => return .add (← env.lookup l) (← env.lookup r)
  | .other 8 [l,r] => return .sub (← env.lookup l) (← env.lookup r)
  | .other 12 [l,r] => return .mul (← env.lookup l) (← env.lookup r)
  | .other 28 [l,r] => return .band (← env.lookup l) (← env.lookup r)
  | _ => none

def parse (env : Terms) : List (Nat × Op) → Option Terms
  | [] => some env
  | (id, op) :: rest => do
    let e ← term env op
    parse ((id,e) :: env) rest

def literal (ds : List (Nat × Op)) (id : Nat) : Option Word := do
  let .lit k ← ds.lookup id | none
  return k

def constants (ds : List (Nat × Op)) : Terms :=
  ds.filterMap fun (v, op) => match op with
    | .lit k => some (v, .lit k)
    | _ => none

structure Update where
  lo : Word
  hi : Word
  update : Expr
  replacement : Expr

def decode (source target : Fn) : Option Update := do
  let [entry, head, b] := source | none
  let [first, last] := target | none
  guard (entry.id = first.id ∧ entry.params = first.params ∧
         entry.defs = first.defs.take entry.defs.length)
  guard (head.id = last.id ∧ head.params = last.params ∧ head.defs = last.defs)
  guard ((defined target).Nodup ∧ (defined source).Nodup)
  let .branch c yes [] no exit := head.term | none
  guard (yes = b.id ∧ yes ≠ no ∧ b.params = [] ∧ last.term = .jump no exit)
  guard (head.defs.all fun d => match d.2 with
    | .lit _ | .other 0 [_,_] => true
    | _ => false)
  let .other 0 [index, bound] ← head.defs.lookup c | none
  let hi ← literal (head.defs ++ entry.defs) bound
  let .jump a args := entry.term | none
  let .jump d back := b.term | none
  let .jump h values := first.term | none
  guard (a = head.id ∧ d = a ∧ h = a ∧ head.params.length = 2 ∧
         args.length = 2 ∧ back.length = 2 ∧ values.length = 2)
  let j := head.params.idxOf index
  guard (j < 2)
  let state ← head.params[1-j]?
  let lo ← literal entry.defs (← args[j]?)
  let literals := constants (entry.defs ++ head.defs)
  let old ← parse ((index,.index) :: (state,.var) :: literals) b.defs
  let .add .index (.lit 1) ← old.lookup (← back[j]?) | none
  let update ← old.lookup (← back[1-j]?)
  let new ← parse [(← args[1-j]?,.var)] (first.defs.drop entry.defs.length)
  let .lit stop ← new.lookup (← values[j]?) | none
  guard (hi = stop)
  let replacement ← new.lookup (← values[1-j]?)
  return ⟨lo,hi,update,replacement⟩

def check (w : Nat) (source target : Fn) : Bool :=
  match decode source target with
  | none => false
  | some u => accepts w u.lo u.hi u.update u.replacement

theorem checked (h : check w source target = true) :
    ∃ u, decode source target = some u ∧ ∀ x,
      Reaches u.hi u.update x u.lo (u.replacement.eval x u.lo, u.hi) ∧
      u.hi.slt u.hi = false := by
  unfold check at h
  split at h
  · contradiction
  next u e => exact ⟨u, e, accepts_sound h⟩

end affine
