import dartc.optimize.grants

namespace layers
open mir

-- Rank d produces k^d leaves followed by p internal nodes, where
-- p = 1 + k + ... + k^(d-1). Every node except the root has one owner.
def parents (k : Nat) : Nat → Nat
  | 0 => 0
  | d+1 => k * parents k d + 1

def nodes (k d : Nat) := k^d + parents k d
def width (k : Nat) := (k + 1) * 8
def bytes (k d : Nat) := nodes k d * width k

theorem next (k d : Nat) : nodes k (d+1) = k * nodes k d + 1 := by
  simp only [nodes,parents,Nat.pow_succ,Nat.left_distrib]
  rw [Nat.mul_comm (k^d),Nat.add_assoc]

theorem root (k d : Nat) : nodes k d = k * parents k d + 1 := by
  induction d with
  | zero => simp [nodes,parents]
  | succ d ih => rw [next,ih,parents]

theorem by_layer (k d : Nat) : parents k (d+1) = nodes k d := by
  rw [parents,root]

-- Lay a level under the previous tree. Each child and parent of that
-- tree is displaced by k^(d+1). The k^d new parents cover the new leaves.
theorem lift_level (k d i j : Nat) :
    k * (k^d + i) + j = k^(d+1) + (k*i + j) := by
  rw [Nat.left_distrib, Nat.pow_succ, Nat.mul_comm k (k^d), Nat.add_assoc (k^d * k)]

theorem stride (h : i < parents k d) (hk : 2 ≤ k) :
    k * i + k ≤ k^d + i := by
  have r := root k d
  unfold nodes at r
  have step := Nat.mul_le_mul_left (k-1) h
  rw [Nat.mul_succ,Nat.sub_mul,Nat.sub_mul] at step
  simp only [Nat.one_mul] at step
  omega

-- After i groups there are p-i left. The next group is entirely
-- initialized. The two cursors meet exactly when the root is ready.
theorem finished (hk : 2 ≤ k) (h : i ≤ parents k d) :
    k*i+1 = k^d+i ↔ i = parents k d := by
  rcases Nat.lt_or_eq_of_le h with lt | rfl
  · have := stride lt hk
    omega
  · have r := root k d
    unfold nodes at r
    omega

theorem child (hk : 2 ≤ k) (h : i < parents k d) (hj : j < k) :
    k*i+j < k^d+i ∧ k^d+i < nodes k d := by
  have := stride h hk
  unfold nodes
  omega

theorem unique {a b i j k : Nat} (ha : a < k) (hb : b < k) (eq : k*i+a = k*j+b) : i=j ∧ a=b := by
  have eq' : i=j := by
    rcases Nat.lt_trichotomy i j with h | h | h
    · have := Nat.mul_le_mul_left k h
      rw [Nat.mul_succ] at this
      omega
    · exact h
    · have := Nat.mul_le_mul_left k h
      rw [Nat.mul_succ] at this
      omega
  subst j
  exact ⟨rfl,by omega⟩

theorem cover (hk : 2 ≤ k) (h : x+1 < nodes k d) :
    ∃ i j, i < parents k d ∧ j < k ∧ x = k*i+j := by
  rw [root] at h
  refine ⟨x/k,x%k,?_, Nat.mod_lt _ (by omega), (Nat.div_add_mod x k).symm⟩
  rw [Nat.div_lt_iff_lt_mul (by omega), Nat.mul_comm]
  omega

theorem fits (h : i < nodes k d) (bound : bytes k d ≤ cap) :
    grants.start base (width k) i + width k ≤ base + cap :=
  Nat.le_trans (grants.inside base (width k) h) (Nat.add_le_add_left bound _)

theorem next_bytes (k d : Nat) : bytes k (d+1) = k * bytes k d + width k := by
  rw [bytes,next,Nat.add_mul,Nat.mul_assoc,Nat.one_mul,bytes]

theorem grow_safe (hk : 2 ≤ k) (hw : width k ≤ cap) :
    bytes k d ≤ (cap - width k) / k ↔ bytes k (d+1) ≤ cap := by
  rw [Nat.le_div_iff_mul_le (by omega), Nat.mul_comm, next_bytes]
  omega

theorem extent (hk : 2 ≤ k) (h : d ≤ limit) : bytes k d ≤ bytes k limit := by
  induction h with
  | refl => exact Nat.le_refl _
  | @step n _ ih =>
    rw [next_bytes]
    have := Nat.mul_le_mul_right (bytes k n) (show 1 ≤ k by omega)
    rw [Nat.one_mul] at this
    omega

theorem rank_step (h : i ≤ limit) (safe : delta ≤ 2^63 - 1 - limit)
    (fits : limit < 2^63) : i+delta < 2^63 := by omega

theorem shift_fits (h : bytes (2^bits) d ≤ 2^33) : bits*d < 64 := by
  have h1 := Nat.mul_le_mul_left (nodes (2^bits) d)
    (show 1 ≤ width (2^bits) from Nat.mul_pos (Nat.succ_pos _) (by decide))
  rw [Nat.mul_one] at h1
  unfold bytes at h
  have h2 : (2^bits)^d ≤ nodes (2^bits) d := Nat.le_add_right _ _
  rw [← Nat.pow_mul] at h2
  apply Nat.lt_of_not_le
  intro bad
  have := Nat.pow_le_pow_right (n := 2) (by decide) bad
  omega

-- Children of each parent occupy consecutive earlier slots.
def frontier (k d i : Nat) := k * (i-k^d)

-- At distance j from the root the complete prefix has nodes k j
-- objects. Its first node is the end of a chain of first children.
def first (k d j : Nat) := nodes k d - nodes k j

theorem grows (hk : 2 ≤ k) (h : i ≤ d) : nodes k i ≤ nodes k d := by
  induction h with
  | refl => exact Nat.le_refl _
  | @step n _ ih =>
    rw [next]
    have inc := Nat.mul_le_mul_right (nodes k n) (show 1 ≤ k by omega)
    rw [Nat.one_mul] at inc
    omega

theorem first_root (k d : Nat) : first k d 0 = nodes k d - 1 := by
  simp [first, nodes, parents]

theorem descend (hk : 2 ≤ k) (h : j < d) :
    k^d ≤ first k d j ∧ first k d j < nodes k d ∧
    frontier k d (first k d j) = first k d (j+1) := by
  have bound : nodes k j ≤ parents k d := by
    cases d with
    | zero => omega
    | succ n => rw [by_layer]; exact grows hk (by omega)
  have pos : 0 < nodes k j := by rw [root]; omega
  have sum : nodes k d = k^d + parents k d := rfl
  have diff : first k d j - k^d = parents k d - nodes k j := by unfold first; omega
  refine ⟨by unfold first; omega, by unfold first; omega, ?_⟩
  rw [frontier, diff, Nat.mul_sub, first, next, root k d]
  omega

theorem first_leaf (hk : 2 ≤ k) : first k d d < k^d := by
  simp only [first, Nat.sub_self]
  exact Nat.pow_pos (by omega)

-- Addition is modulo 2^64. Children may be visited in any order.
def recursive (k : Nat) (a b : Word) : Nat → Word
  | 0 => a
  | d+1 => BitVec.ofNat 64 k * recursive k a b d + b

def linear (leaves : Nat) (a b : Word) : Nat → Word
  | 0 => 0
  | i+1 => linear leaves a b i + (if i < leaves then a else b)

theorem linear_value (leaves i : Nat) (a b : Word) :
    linear leaves a b i =
      BitVec.ofNat 64 (min leaves i) * a + BitVec.ofNat 64 (i-leaves) * b := by
  induction i with
  | zero => simp [linear]
  | succ i ih =>
    rw [linear, ih]
    split
    next h =>
      rw [Nat.min_eq_right (Nat.le_of_lt h),Nat.min_eq_right h,
        Nat.sub_eq_zero_of_le h,Nat.sub_eq_zero_of_le (Nat.le_of_lt h)]
      simp [BitVec.ofNat_add,BitVec.add_mul]
    next h =>
      rw [Nat.min_eq_left (by omega),Nat.min_eq_left (by omega),
        show i+1-leaves = i-leaves+1 by omega,BitVec.ofNat_add,BitVec.add_mul]
      simp [BitVec.add_assoc]

theorem reduction (k d : Nat) (a b : Word) :
    linear (k^d) a b (nodes k d) = recursive k a b d := by
  rw [linear_value,nodes,Nat.min_eq_left (by omega),Nat.add_sub_cancel_left]
  induction d with
  | zero => simp [parents, recursive]
  | succ d ih =>
    rw [recursive,← ih,parents,Nat.pow_succ,Nat.mul_comm (k^d)]
    rw [BitVec.ofNat_mul,BitVec.ofNat_add,BitVec.ofNat_mul,BitVec.add_mul,BitVec.mul_add]
    simp [BitVec.mul_assoc,BitVec.add_assoc]


-- Read the leftmost field of the current object, advance once for
-- a parent, and stop at the first null. The machine accumulator after
-- j steps equals the value of every subtree of height j.
def readings (base k d j count : Nat) :=
  (List.range count).map fun i => grants.start base (width k) (first k d (j+i)) + 8

inductive Fold (base k d : Nat) (a b : Word) :
    Nat → Word → List Nat → Word → Prop where
  | terminal (h : i < k^d) :
    Fold base k d a b i s [grants.start base (width k) i + 8] s
  | parent (h : k^d ≤ i) (bound : i < nodes k d)
      (more : Fold base k d a b (frontier k d i) (BitVec.ofNat 64 k * s + b) tail r) :
    Fold base k d a b i s ((grants.start base (width k) i + 8) :: tail) r

theorem walk (hk : 2 ≤ k) (levels : j + n = d) :
    Fold base k d a b (first k d j) (recursive k a b j)
      (readings base k d j (n+1)) (recursive k a b d) := by
  induction n generalizing j with
  | zero =>
    simp only [Nat.add_zero] at levels
    subst j
    simpa [readings] using
      (Fold.terminal (base := base) (a := a) (b := b)
        (s := recursive k a b d) (first_leaf hk))
  | succ n ih =>
    obtain ⟨h, lt, eq⟩ := descend hk (show j < d by omega)
    have rest := ih (j:=j+1) (by omega)
    rw [recursive, ← eq] at rest
    have step := Fold.parent h lt rest
    have path : readings base k d j (n+1+1) =
        (grants.start base (width k) (first k d j) + 8) :: readings base k d (j+1) (n+1) := by
      unfold readings
      rw [List.range_succ_eq_map, List.map_cons, List.map_map]
      simp [Function.comp_def, Nat.add_assoc, Nat.succ_add]
    rw [path]
    exact step

-- Read the constructor before and after terminal-arm expansion. Check
-- both forms with an independent object interpreter. Fresh object
-- identities distinguish child slots even when their contents agree.
def leaf (tag k : Nat) : grants.Obj := ⟨tag, List.replicate k (.scalar 0)⟩

def expansion (tag k : Nat) : grants.Result :=
  (List.replicate k (leaf tag k) ++ [⟨tag,(List.range k).map .ref⟩],.ref k)

def constructor (f g : Fn) (tag k : Nat) : Bool :=
  match grants.plan f g with
  | none => false
  | some p =>
    decide (p.stop = 0 ∧ p.threshold = 1 ∧
      grants.runCase p p.base grants.noCall 0 [] = some ([leaf tag k],.ref 0) ∧
      grants.source p = some (expansion tag k) ∧
      grants.direct p = some (expansion tag k))

-- Evaluate each path of the original reader symbolically. The sum
-- includes an occurrence of the corresponding field for each call.
inductive Term where
  | child (i : Nat)
  | test (missing : Bool)
  | sum (value : Word) (children : List Nat)

abbrev Terms := List (Nat × Term)

def operate (obj k : Nat) (empty : Bool) (env : Terms) (op : Op) : Option Term := do
  match op with
  | .read o i =>
    guard (obj = o ∧ i < k)
    return .child i
  | .other 6 [o] =>
    let some (.child _) := env.lookup o | none
    return .test empty
  | .lit w => return .sum w []
  | .call [v] =>
    guard (!empty)
    let some (.child i) := env.lookup v | none
    return .sum 0 [i]
  | .add l r =>
    let some (.sum a xs) := env.lookup l | none
    let some (.sum b ys) := env.lookup r | none
    return .sum (a+b) (xs ++ ys)
  | _ => none

def evaluate (f : Fn) (obj k : Nat) (empty : Bool) :
    Nat → Block → Terms → Option (Word × List Nat)
  | 0, _, _ => none
  | n+1, blk, before => do
    let env ← blk.defs.foldlM (fun env (v,op) => do
      let term ← operate obj k empty env op
      return (v,term)::env) before
    match blk.term with
    | .branch cond yes [] no [] =>
      let some (.test ok) := env.lookup cond | none
      let target ← find f (if ok then yes else no)
      guard target.params.isEmpty
      evaluate f obj k empty n target env
    | endOp =>
      let v ← returned f endOp
      let some (.sum w xs) := env.lookup v | none
      return (w,xs)

def reader (f : Fn) (k : Nat) : Option (Word × Word) := do
  let first :: _ := f | none
  let [obj] := first.params | none
  let (a,[]) ← evaluate f obj k true f.length first [] | none
  let (b,xs) ← evaluate f obj k false f.length first []
  guard (xs.length = k ∧ (List.range k).all xs.contains)
  return (a,b)

def slots (base tag k d i : Nat) : List Nat :=
  tag :: (List.range k).map fun j =>
    if i < k^d then 0 else grants.start base (width k) (frontier k d i+j)

structure Trace where
  root : Nat
  image : List Nat
  writes : List Nat
  reads : List Nat
  result : Word
  deriving DecidableEq

-- The first field is sufficient to distinguish the arms, since every
-- sibling is null at a leaf and every sibling is fresh at a parent.
def expected (base tag k d : Nat) (a b : Word) : Trace :=
  let n := nodes k d
  ⟨grants.start base (width k) (n-1),
    (List.range n).flatMap (slots base tag k d),
    (List.range (n*(k+1))).map (grants.start base 8),
    readings base k d 0 (d+1),
    linear (k^d) a b n⟩

def accepts (f g r : Fn) (base tag k d : Nat) (t : Trace) : Bool :=
  match reader r k with
  | none => false
  | some (a,b) =>
    constructor f g tag k && decide (2 ≤ k ∧ 0 < base ∧ base + bytes k d < 2^64 ∧
      t = expected base tag k d a b)

theorem correct (ok : accepts f g r base tag k d t = true) :
    ∃ a b, reader r k = some (a,b) ∧ constructor f g tag k = true ∧ 2 ≤ k ∧
      0 < base ∧ base + bytes k d < 2^64 ∧ t = expected base tag k d a b ∧
      t.result = recursive k a b d ∧
      Fold base k d a b (nodes k d - 1) a t.reads t.result := by
  unfold accepts at ok
  split at ok
  next => contradiction
  next a b read =>
    simp only [Bool.and_eq_true, decide_eq_true_eq] at ok
    obtain ⟨built,hk,hb,size,rfl⟩ := ok
    refine ⟨a,b,read,built,hk,hb,size,rfl,reduction k d a b,?_⟩
    have h := walk (d:=d) (base:=base) (a:=a) (b:=b) hk (Nat.zero_add d)
    rw [first_root,recursive] at h
    simp only [expected, reduction]
    exact h


-- Recover the controlling test from emitted word operations. A certificate
-- may propose a protected set. Check every way into it and every value
-- flowing back to the test, independently of the lowering analysis.
structure Gate where
  test : Nat
  rank : Nat
  high : Nat
  inside : List Nat

def literal (f : Fn) (id : Nat) : Option Nat := do
  let some (.lit w) := (f.flatMap Block.defs).lookup id | none
  return w.toNat

def readsBound (f : Fn) (g : Gate) : Bool := Id.run do
  let some b := find f g.test | return false
  let .branch c _ [] _ [] := b.term | return false
  if b.params != [g.rank] then return false
  match b.defs.lookup c with
  | some (.other 0 [x,y]) =>
    return x == g.rank && literal f y == some (g.high+1) && g.high+1 < 2^63
  | some (.other 1 [cmp,z]) =>
    let some (.other 0 [x,y]) := b.defs.lookup cmp | return false
    return y == g.rank && literal f z == some 0 && literal f x == some g.high
  | _ => return false

inductive Update where
  | keep
  | set (value : Nat)
  | inc (step : Nat)
  | invalid

structure Hop where
  src : Nat
  dst : Nat
  positive : Bool
  change : Update

def incoming (g : Gate) (f : Fn) (b : Block) (dest : Nat) (args : List Nat) : Update :=
  if dest != g.test then .keep else
  match args with
  | [v] =>
    match literal f v with
    | some c => .set c
    | none =>
      if v = g.rank then .keep else
      match b.defs.lookup v with
      | some (.add x y) =>
        match literal f y with
        | some n => if x = g.rank then .inc n else .invalid
        | _ => .invalid
      | _ => .invalid
  | _ => .invalid

def paths (f : Fn) (g : Gate) := f.flatMap fun b =>
  let edge := fun dest args positive =>
    Hop.mk b.id dest positive (incoming g f b dest args)
  match b.term with
  | .ret _ => []
  | .branch _ y ys n ns => [edge y ys true, edge n ns false]
  | .jump dest args => [edge dest args false]

def allowed (g : Gate) (e : Hop) : Bool :=
  match e.change with
  | .keep => !g.inside.contains e.dst || g.inside.contains e.src ||
      (e.src == g.test && e.positive)
  | .set n => !g.inside.contains e.dst && n < 2^63
  | .inc n => !g.inside.contains e.dst && g.inside.contains e.src && g.high+n < 2^63
  | .invalid => false

def guardOk (f : Fn) (g : Gate) :=
  readsBound f g && g.high < 2^63 && !g.inside.contains g.test &&
    f.head?.any (fun b => !g.inside.contains b.id) && (paths f g).all (allowed g)

inductive Arrival (f : Fn) (g : Gate) : Nat → Nat → Prop where
  | start (head : f.head? = some b) : Arrival f g b.id 0
  | follow (prev : Arrival f g e.src x) (edge : e ∈ paths f g)
      (passed : e.src = g.test → e.positive = true → x ≤ g.high)
      (next : match e.change with
        | .keep => v = x
        | .set n => v = n
        | .inc n => v = (x+n) % 2^64
        | .invalid => True) :
      Arrival f g e.dst v

theorem range_safe {id : Nat} (ok : guardOk f g = true) (reach : Arrival f g id v) :
    v < 2^63 ∧ (id ∈ g.inside → v ≤ g.high) := by
  simp only [guardOk,Bool.and_eq_true, List.all_eq_true] at ok
  obtain ⟨⟨_,entry⟩,edges⟩ := ok
  induction reach with
  | start head =>
    simp [head] at entry
    exact ⟨by decide,fun h => absurd h entry⟩
  | @follow x e v _ m passed next ih =>
    have a := edges e m
    cases he : e.change with
    | invalid => simp [allowed,he] at a
    | keep =>
      simp only [he] at next
      simp [allowed,he] at a
      exact ⟨next ▸ ih.1,fun dst => by
        rw [next]
        rcases a with (bad | src) | ⟨test,yes⟩
        · exact absurd dst bad
        · exact ih.2 src
        · exact passed test yes⟩
    | set n =>
      simp only [he] at next
      simp [allowed,he] at a
      exact ⟨next ▸ a.2, fun dst => absurd dst a.1⟩
    | inc n =>
      simp only [he] at next
      simp [allowed,he] at a
      have := ih.2 a.1.2
      rw [next,Nat.mod_eq_of_lt (by omega)]
      exact ⟨by omega,fun dst => absurd dst a.1.1⟩


structure Area where
  depth : Nat
  kept : Nat
  total : Nat
  site : Nat
  deriving DecidableEq

-- In the two callers under test only an allocation, a destination
-- address, constructors and readers may use the grant. Look at all
-- uses, including transfer arguments, not just the last call.
def observed (f : Fn) (g : Gate) (tag : Nat) : Option Area := do
  let first :: _ := f | none
  let special := fun (p : Nat × Op) => match p.2 with
    | .call _ | .other 2 _ | .other 3 _ | .other 4 _ | .frame _ => true
    | _ => false
  let [(base,.other 3 [shape,total]),(temp,.other 4 [ptr,kept]),
       (p,.call [depth,r])] := first.defs.filter special | none
  guard (ptr = base ∧ r = base ∧ literal f shape = some tag)
  let rest : List (Nat × Nat × Op) := f.tail.flatMap fun b =>
    (b.defs.filter special).map fun (v,o) => (b.id,v,o)
  let [(site,x,.call [n,t]),(use,_,.other 2 [y]),(_,_,.other 2 [z])] := rest | none
  guard (n = g.rank ∧ t = temp ∧ site = use ∧ x = y ∧ p = z ∧ x ≠ p)
  let privateRef := fun v => [base,temp,p,x].contains v
  guard (f.all fun b => !b.term.inputs.any privateRef &&
    b.defs.all (fun d => special d || !d.2.inputs.any privateRef))
  return ⟨← literal f depth,← literal f kept,← literal f total,site⟩

def reserves (f : Fn) (g : Gate) (tag k cap : Nat) (a : Area) : Bool :=
  guardOk f g && observed f g tag == some a &&
    decide (2 ≤ k ∧ a.site ∈ g.inside ∧ a.kept = bytes k a.depth ∧
      a.total = a.kept + bytes k g.high ∧ a.total ≤ cap)

-- The caller can start another construction only after returning from
-- the consumer. Each object has room even on the last legal iteration.
theorem no_overlap (ok : reserves f g tag k cap a = true)
    (reach : Arrival f g a.site d) (old : i < nodes k a.depth) (fresh : j < nodes k d) :
    observed f g tag = some a ∧
    grants.start base (width k) i + width k ≤ grants.start (base+a.kept) (width k) j ∧
    grants.start (base+a.kept) (width k) j + width k ≤ base+a.total ∧
    a.total ≤ cap := by
  simp only [reserves,Bool.and_eq_true,beq_iff_eq,decide_eq_true_eq] at ok
  obtain ⟨⟨guarded,seen⟩,hk,site,kept,total,bound⟩ := ok
  have h := (range_safe guarded reach).2 site
  have first := fits (base := base) old (Nat.le_of_eq kept.symm)
  have last := fits (base := base+a.kept) fresh (extent hk h)
  unfold grants.start at *
  exact ⟨seen,by omega,by omega,bound⟩

-- Exposing a unary builder or sharing it with another caller must keep
-- its ordinary arity. Check every external call in the lowered program.
def privateTo (exposed : Bool) (users : List Nat) : Prop :=
  exposed = false ∧ users ≠ [] ∧ ∀ u ∈ users, users.head? = some u

instance (e : Bool) (us : List Nat) : Decidable (privateTo e us) := by
  unfold privateTo
  infer_instance

def destination (exposed : Bool) (users : List Nat)
    (params : Nat) (calls : List (Nat × Nat)) : Bool :=
  let n := if privateTo exposed users then 2 else 1
  decide (params = n ∧ calls = users.map fun u => (u, n))

theorem oneOwner (h : destination e us n cs = true) :
    (n = 2 ↔ privateTo e us) ∧ cs = us.map fun u => (u, n) := by
  unfold destination at h
  split at h
  · simp only [decide_eq_true_eq] at h
    obtain ⟨rfl, rfl⟩ := h
    exact ⟨iff_of_true rfl ‹privateTo e us›, rfl⟩
  · simp only [decide_eq_true_eq] at h
    obtain ⟨rfl, rfl⟩ := h
    exact ⟨iff_of_false (by decide) ‹¬ privateTo e us›, rfl⟩

end layers
