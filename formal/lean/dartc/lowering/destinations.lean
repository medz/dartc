import dartc.optimize.blocks
import dartc.runtime.layout

/- Storage for a closed command. A call with a reference parameter or
   reference result can share identities with its caller. It must get
   all storage from that caller. The other activations own their objects.
   A service or earlier callee contributes its declared demand at *each*
   call, including two calls with identical arguments. -/
namespace destinations
open mir

structure Body where
  input : Fn
  root : Bool
  references : Bool
  params : List Nat
  -- Result, original target and operands, actual storage operand.
  sites : List (Nat × List Nat × List Nat)
  returns : List Nat

abbrev Need := Nat × List Nat × Nat

def demand (prior : List Nat) (b : Body) : List Need :=
  (b.input.flatMap Block.defs).filterMap fun (id, op) =>
    match op with
    | .new fields => some (id, [], heap_layout.Shape.bytes ⟨0,fields,[],0,[]⟩)
    | .call (t :: xs) => some (id, t :: xs, prior[t]?.getD 0)
    | _ => none

def size (xs : List Need) := (xs.map (·.2.2)).sum

-- No caller-selected offset is taken from the compiler's layout plan.
def site (base : Option Nat) (off : Nat) (x : Need) :=
  let (id, args, n) := x
  let address := if n = 0 then [] else
    match base with
    | none => [n]
    | some p => [p, off]
  (id, args, address)

def layout (base : Option Nat) (off : Nat) : List Need → List (Nat × List Nat × List Nat)
  | [] => []
  | x :: rest => site base off x :: layout base (off + x.2.2) rest

def successors : End → List Nat
  | .ret _ => []
  | .jump b _ => [b]
  | .branch _ yes _ no _ => [yes, no]

def forward : Fn → Bool
  | [] => true
  | b :: rest => (successors b.term).all (rest.map Block.id).contains && forward rest

-- With unique block labels each successor is strictly later, even
-- when the numerical order of labels differs from the block order.
theorem step {id : Nat} (h : forward (pre ++ b :: rest) = true)
    (edge : id ∈ successors b.term) : id ∈ rest.map Block.id := by
  induction pre with
  | nil =>
    simp only [List.nil_append, forward, Bool.and_eq_true, List.all_eq_true] at h
    simpa using h.1 id edge
  | cons _ _ ih =>
    simp only [List.cons_append, forward, Bool.and_eq_true] at h
    exact ih h.2

-- The encoder preserves potential publication and unknown services as
-- distinct operations. A call can only use a previously validated body.
def closed (prior : List Nat) (f : Fn) := f.all fun b => b.defs.all fun (_,op) =>
  match op with
  | .call (t :: _) => decide (t < prior.length)
  | .new _ | .other 0 _ | .write .. | .read .. => true
  | _ => false

theorem earlier (ok : closed prior f = true) (block : b ∈ f)
    (site : (x, Op.call (t :: args)) ∈ b.defs) : t < prior.length := by
  have defn := List.all_eq_true.mp (List.all_eq_true.mp ok b block) _ site
  simpa using defn

def request (prior : List Nat) (b : Body) :=
  if b.references then size (demand prior b) else 0

def own (prior : List Nat) (b : Body) :=
  if b.references then 0 else size (demand prior b)

def base (prior : List Nat) (b : Body) :=
  if request prior b = 0 then none else b.params.getLast?

def signature (prior : List Nat) (b : Body) : Bool :=
  match b.input with
  | [] => false
  | head :: _ =>
    if request prior b = 0 then decide (b.params = head.params)
    else match b.params.getLast? with
      | none => false
      | some p => decide (b.root = false ∧ head.params.length < 6 ∧
          p ∉ defined b.input ∧ b.params = head.params ++ [p])

def valid (prior : List Nat) (budget : Nat) (b : Body) : Bool :=
  let xs := demand prior b
  let outs := b.input.filterMap fun block =>
    match block.term with | .ret x => some x | _ => none
  closed prior b.input && signature prior b &&
    decide (((defined b.input).Nodup ∧ (b.input.map Block.id).Nodup) ∧ size xs ≤ budget ∧
      (size xs = 0 ∨ forward b.input = true) ∧
      b.sites = layout (base prior b) 0 xs ∧ b.returns = outs)

def accepts (prior : List Nat) (budget : Nat) : List Body → Bool
  | [] => true
  | b :: rest => valid prior budget b &&
      accepts (prior ++ [request prior b]) (budget - own prior b) rest

-- A nonempty reservation at a reference boundary cannot be owned here
-- and cannot be an external entry. Every callee is checked with a smaller
-- list of outstanding bodies and the owner's full charge removed.
theorem owner (ok : accepts prior budget (b :: rest) = true)
    (nonempty : size (demand prior b) ≠ 0) :
    (own prior b ≠ 0 → b.references = false) ∧
    (b.references = true → b.root = false ∧ ∃ p, base prior b = some p) ∧
    forward b.input = true ∧ size (demand prior b) ≤ budget ∧
    accepts (prior ++ [request prior b]) (budget - own prior b) rest = true := by
  simp only [accepts,valid,Bool.and_eq_true,decide_eq_true_eq] at ok
  obtain ⟨⟨⟨_, sig⟩, _, bound, direction, _⟩, tail⟩ := ok
  refine ⟨by cases h : b.references <;> simp [own,h], ?_,
    direction.resolve_left nonempty, bound, tail⟩
  intro refs
  simp only [signature, request, refs, ↓reduceIte, nonempty] at sig
  split at sig
  · contradiction
  split at sig
  · contradiction
  next p eq =>
    exact ⟨(of_decide_eq_true sig).1, p, by simp [base,request,refs,nonempty,eq]⟩

-- Every site, including a grant passed to a callee, starts after all
-- preceding demands and ends inside the given area. Applied at successive
-- levels, this nests all descendant allocations inside that one slice.
theorem interval (ok : valid prior budget b = true)
    (pos : demand prior b = pre ++ x :: post) :
    site (base prior b) (size pre) x ∈ b.sites ∧
    size pre + x.2.2 ≤ size (demand prior b) := by
  simp only [valid,Bool.and_eq_true,decide_eq_true_eq] at ok
  rw [ok.2.2.2.2.1, pos]
  constructor
  · suffices ∀ n, site (base prior b) (n + size pre) x ∈
        layout (base prior b) n (pre ++ x :: post) by simpa using this 0
    clear pos
    induction pre with
    | nil => simp [layout,size]
    | cons y ys ih =>
      intro n
      simp only [List.cons_append,layout,List.mem_cons]
      right
      simpa [size, Nat.add_assoc] using ih (n + y.2.2)
  · simp [size]

theorem separate (pre middle : List Need) (x : Need) :
    size pre + x.2.2 ≤ size (pre ++ x :: middle) := by
  simp [size]

-- The real one-key caller. The first area holds the incoming integer
-- plus three. The second belongs to the callee. Include the return and
-- all register moves up to the call, so a premature pop cannot pass.
def entryCode (arm : Bool) (k n : Nat) : List (List Nat) :=
  let cap := k + n
  if arm then
    let saved := cap / 8 * 0x8000
    [[0xd10003ff + (cap+16)*1024], [0xa9007bfd + saved], [0x910003fd + cap*1024],
     [0x91000c00], [0x910003e1], [0xf9000420], [0x910003e0 + k*1024],
     [0xaa0103f0], [0xaa0003e1], [0xaa1003e0], [0x94000000],
     [0xa9407bfd + saved], [0x910003ff + (cap+16)*1024], [0xd65f03c0]]
  else
    [[0x55], [0x48,0x89,0xe5], [0x48,0x81,0xec,cap%256,cap/256,0,0],
     [0x48,0x8d,0x47,3], [0x48,0x8d,0x3c,0x24], [0x48,0x89,0x47,8],
     [0x48,0x8d,0x74,0x24,k], [0xe8,0,0,0,0], [0xc9], [0xc3]]

def entry (prior : List Nat) (b : Body) (arm : Bool) (atCall : Nat)
    (code : List (List Nat)) : Bool :=
  match demand prior b with
  | [(x,[],k),(_, [_, y],n)] =>
    decide (x = y ∧ b.references = false ∧ k = 16 ∧ n > 0 ∧
      (k+n) % 16 = 0 ∧ k+n ≤ 504 ∧ atCall = (if arm then 40 else 28) ∧
      code = entryCode arm k n)
  | _ => false

theorem native (ok : entry prior b arm atCall code = true) :
    ∃ n, own prior b = 16 + n ∧ 0 < n ∧ code = entryCode arm 16 n := by
  unfold entry at ok
  split at ok
  · next x k a c y n eq =>
      obtain ⟨_, h, rfl, pos, _, _, _, same⟩ := of_decide_eq_true ok
      exact ⟨n, by simp [own,h,eq,size], pos, same⟩
  · contradiction

end destinations
