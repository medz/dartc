import dartc.optimize.blocks

namespace chains
open mir

-- A field selector is 0 for the incoming index, 1 for zero and 2 for one.
-- The link is a reference, independent of the scalar field selectors.
structure Plan where
  tag : Nat
  link : Nat
  fields : List Nat

def stores (p : Plan) : List (Nat × Op) :=
  p.fields.zipIdx.map fun (k,i) =>
    (8+i, if i = p.link then .write 7 i 6
          else .other 3 [7, i, if k = 0 then 0 else if k = 1 then 1 else 4])

-- The recursive call returns before the allocation. The only uses of the
-- new object are the stores above and the return.
def source (p : Plan) : Fn := [
  ⟨0, [0], [(1, .lit 0), (2, .other 0 [0,1])], .branch 2 1 [] 2 []⟩,
  ⟨1, [], [(3, .other 5 [])], .ret 3⟩,
  ⟨2, [], [(4, .lit 1), (5, .other 1 [0,4]), (6, .call [5]),
    (7, .other 2 [p.tag, p.fields.length])] ++ stores p, .ret 7⟩]

def target (p : Plan) : Fn :=
  [⟨0, [0], [(7, .other 4 (0 :: p.tag :: p.link :: p.fields))], .ret 7⟩]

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

def accepts (f g : Fn) (p : Plan) (base n : Nat)
    (sizes : List Nat) (out : Output) : Bool :=
  decide ((defined g).Nodup ∧ p.link < p.fields.length ∧
    f = source p ∧ g = target p ∧ sizes.sum = n ∧
    out.grants = sizes.map (fun k => k * width p) ∧
    out.result = head p base n ∧ out.words = fill p base 0 [] sizes) &&
  p.fields.all (· ≤ 2)

theorem accepts_sound {f g : Fn} {p : Plan} {base n : Nat}
    {sizes : List Nat} {out : Output} (ok : accepts f g p base n sizes out = true) :
    f = source p ∧ g = target p ∧
    out.result = head p base n ∧ out.words = recursive p base n := by
  simp only [accepts, Bool.and_eq_true, decide_eq_true_eq] at ok
  rcases ok with ⟨⟨_, _, src, dst, rfl, _, result, words⟩, _⟩
  exact ⟨src, dst, result, words.trans (by simpa [recursive] using fill_correct p base 0 sizes)⟩

end chains
