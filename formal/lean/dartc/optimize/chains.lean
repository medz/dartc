import dartc.optimize.blocks

namespace chains
open mir

-- Zero selects the index. A positive selector encodes its predecessor.
-- The link is a reference, independent of the scalar field selectors.
structure Plan where
  tag : Nat
  link : Nat
  fields : List Nat

-- Interpret the source step on a symbolic index. There is exactly one
-- private allocation and one recursive result. Neither can escape except
-- by the link and the return. The allocation may precede the call.
inductive Term where
  | index | smaller | prior | fresh | word (v : Nat)
  deriving DecidableEq

structure State where
  env : List (Nat × Term)
  tag : Option Nat := none
  cells : List Term := []
  called : Bool := false

def write (s : State) (o i v : Nat) (ref : Bool) : Option State := do
  guard (s.env.lookup o = some .fresh ∧ i < s.cells.length)
  let some value := s.env.lookup v | none
  match value with
  | .prior => guard ref
  | .word x => guard (ref = false ∨ x = 0)
  | .index => guard (!ref)
  | _ => failure
  return { s with cells := s.cells.set i value }

def observe (s : State) (d : Nat × Op) : Option State := do
  let put := fun t => { s with env := (d.1,t) :: s.env }
  match d.2 with
  | .lit bits => return put (.word bits.toNat)
  | .other 5 [] => return put (.word 0)
  | .other 1 [x,y] =>
    guard (s.env.lookup x = some .index ∧ s.env.lookup y = some (.word 1))
    return put .smaller
  | .call [x] =>
    guard (s.called = false ∧ s.env.lookup x = some .smaller)
    return { put .prior with called := true }
  | .other 2 [tag,n] =>
    guard s.tag.isNone
    return { put .fresh with tag := some tag, cells := List.replicate n (.word 0) }
  | .other 3 [o,i,v] => write s o i v false
  | .write o i v => write s o i v true
  | _ => none

-- Read the branch and both returns independently of the optimized body.
def readStep (f : Fn) : Option (Nat × Nat × Nat × Nat × List Term) := do
  let ⟨b,[n],[(z,.lit w),(t,.other 0 [x,y])],.branch c a [] d []⟩ :: _ := f | none
  guard (w = 0 ∧ c = t ∧ ((x = n ∧ y = z) ∨ (x = z ∧ y = n)))
  let some ⟨_,[],[(r,.other 5 [])],stop⟩ := mir.find f a | none
  guard (returned f stop = some r)
  let some ⟨_,[],ds,finish⟩ := mir.find f d | none
  let o ← returned f finish
  let s ← ds.foldlM observe {env := [(n,.index),(z,.word 0)]}
  guard (s.called = true ∧ s.env.lookup o = some .fresh)
  let tag ← s.tag
  return (b,n,o,tag,s.cells)

def terms (p : Plan) : List Term :=
  p.fields.zipIdx.map fun (k,i) =>
    if i = p.link then .prior else if k = 0 then .index else .word (k-1)

def value (n tail : Nat) : Term → Nat
  | .prior => tail
  | .index => n
  | .word v => v
  | _ => 0

def target (b n o : Nat) (p : Plan) : Fn :=
  [⟨b, [n], [(o, .other 4 (n :: p.tag :: p.link :: p.fields))], .ret o⟩]

def width (p : Plan) := (1 + p.fields.length) * 8

-- A grant starts at base. This address names exactly the object returned
-- by the previous call, including null when that call was the base case.
def head (p : Plan) (base : Nat) : Nat → Nat
  | 0 => 0
  | n+1 => base + n * width p

def row (p : Plan) (base n : Nat) : List Nat :=
  p.tag :: p.fields.zipIdx.map fun (k,i) =>
    if i = p.link then head p base n else if k = 0 then n+1 else k-1

def recursive (p : Plan) (base : Nat) : Nat → List (List Nat)
  | 0 => []
  | n+1 => row p base n :: recursive p base n

-- Grants can split the work at any boundary. Appending k nodes to a
-- complete prefix preserves the order in which the recursive calls return.
def emit (p : Plan) (base start k : Nat) (tail : List (List Nat)) :=
  (List.range k).foldl (fun a i => row p base (start+i) :: a) tail

theorem emit_correct (p : Plan) (base start k : Nat) :
    emit p base start k (recursive p base start) = recursive p base (start+k) := by
  induction k with
  | zero => simp [emit]
  | succ k ih =>
    unfold emit at *
    rw [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil, ih]
    rfl

def fill (p : Plan) (base start : Nat) (tail : List (List Nat)) :
    List Nat → List (List Nat)
  | [] => tail
  | k :: ks => fill p base (start+k) (emit p base start k tail) ks

theorem fill_correct (p : Plan) (base start : Nat) (sizes : List Nat) :
    fill p base start (recursive p base start) sizes =
      recursive p base (start + sizes.sum) := by
  induction sizes generalizing start with
  | nil => rfl
  | cons k ks ih =>
    rw [fill, emit_correct, ih, List.sum_cons, Nat.add_assoc]

structure Output where
  grants : List Nat
  result : Nat
  words : List (List Nat)

-- The symbolic fields of the source step give exactly the observable
-- row at every depth, independently of the order of private allocations.
theorem step_correct (p : Plan) (base n : Nat) :
    p.tag :: (terms p).map (value (n+1) (head p base n)) = row p base n := by
  unfold terms row
  rw [List.map_map]
  congr 1
  apply List.map_congr_left
  rintro ⟨k,i⟩ _
  by_cases h : i = p.link <;> by_cases hz : k = 0 <;> simp [h,hz,value]

def accepts (f g : Fn) (p : Plan) (base n : Nat)
    (sizes : List Nat) (out : Output) : Bool :=
  match readStep f with
  | some (b,x,o,tag,cells) =>
    decide ((defined f).Nodup ∧ (defined g).Nodup ∧ p.link < p.fields.length ∧
      tag = p.tag ∧ cells = terms p ∧ g = target b x o p ∧ sizes.sum = n ∧
      out.grants = sizes.map (fun k => k * width p) ∧
      out.result = head p base n ∧ out.words = fill p base 0 [] sizes)
  | none => false

theorem accepts_sound {f g : Fn} {p : Plan} {base n : Nat}
    {sizes : List Nat} {out : Output} (ok : accepts f g p base n sizes out = true) :
    (∃ b x o, readStep f = some (b,x,o,p.tag,terms p) ∧ g = target b x o p) ∧
    out.result = head p base n ∧ out.words = recursive p base n := by
  unfold accepts at ok
  split at ok
  · rename_i b x o tag cells obs
    simp only [decide_eq_true_eq] at ok
    rcases ok with ⟨_, _, _, rfl, rfl, dst, rfl, _, result, words⟩
    exact ⟨⟨b,x,o,obs,dst⟩, result, words.trans
      (by simpa [recursive] using fill_correct p base 0 sizes)⟩
  · contradiction

-- An adjacent link is a prediction only. The cold transfer must be
-- exactly the original jump, and the hot one may substitute the proposed
-- address only for the value compared by the branch.
def substitutes (seen guess : Nat) : List Nat → List Nat → Bool
  | [], [] => true
  | a::xs, b::ys =>
    decide (a = b ∨ (a = seen ∧ b = guess)) && substitutes seen guess xs ys
  | _, _ => false

theorem substitutes_sound {seen guess : Nat} {old fast : List Nat} (ρ : Env)
    (same : ρ seen = ρ guess) (ok : substitutes seen guess old fast = true) :
    fast.map ρ = old.map ρ := by
  induction old generalizing fast with
  | nil => cases fast <;> simp_all [substitutes]
  | cons a xs ih =>
    cases fast with
    | nil => contradiction
    | cons b ys =>
      simp only [substitutes, Bool.and_eq_true, decide_eq_true_eq] at ok
      have tail := ih ok.2
      rcases ok.1 with h | ⟨rfl,rfl⟩
      · simp [h, tail]
      · simp [same, tail]

-- The step prefix uses the same field offsets as ordinary lowering.
-- The only extra definitions are a constant, an addition and equality.
def guardShape (original output : Fn) (site base miss : Nat)
    (delta : Word) (seen guess : Nat) (fast slow : List Nat) : Bool :=
  match find original site with
  | some ⟨b, params, defs, .jump target args⟩ =>
    let step : Block :=
      ⟨b, params, defs ++ [(guess-1,.lit delta), (guess,.add base (guess-1)),
        (guess+1,.other 0 [seen,guess])], .branch (guess+1) target fast miss []⟩
    let cold : Block := ⟨miss, [], [], .jump target slow⟩
    decide ((defined output).Nodup ∧ (output.map Block.id).Nodup ∧ args = slow ∧
      (∃ d ∈ defs, d.1 = seen ∧ (match d.2 with | .other 2 [x,_] => x == base | _ => false) = true) ∧
      output = original.flatMap (fun a => if a.id = site then [step, cold] else [a])) &&
      arities output && substitutes seen guess slow fast
  | _ => false

theorem guard_sound {original output site base miss delta seen guess fast slow}
    (ok : guardShape original output site base miss delta seen guess fast slow = true) (ρ : Env) :
    (if ρ seen = ρ guess then fast else slow).map ρ = slow.map ρ := by
  unfold guardShape at ok
  split at ok
  · split
    · exact substitutes_sound ρ (by assumption) (Bool.and_eq_true _ _ |>.mp ok).2
    · rfl
  · contradiction

end chains
