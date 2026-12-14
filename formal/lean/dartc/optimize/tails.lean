import dartc.optimize.blocks

/- A jump to a block that only returns its parameter can return the
   argument here. A recursive call in that position is a tail transfer. -/
namespace tails
open mir

-- In a returning sequence each identity block is distinct. Inspect at
-- most one copy of every block. A cycle has no return to shortcut.
def through (f : Fn) : Nat → End → Option Nat
  | 0, _ => none
  | _+1, .ret v => some v
  | k+1, .jump b [v] =>
    match find f b with
    | some ⟨_,[p],[],u⟩ => if through f k u = some p then some v else none
    | _ => none
  | _+1, _ => none

theorem through_run (h : through f k t = some w) (run : Run f step ρ [] t s r s') :
    r = ρ w ∧ s' = s := by
  induction k generalizing ρ t w with
  | zero => simp [through] at h
  | succ k ih =>
    unfold through at h
    split at h
    · contradiction
    · cases h; cases run; exact ⟨rfl, rfl⟩
    · rename_i b v eq
      cases eq
      split at h
      · rename_i id p u found
        split at h
        · rename_i next
          cases h
          cases run with
          | jump found' rest =>
            rw [found] at found'; cases found'
            simpa [mir.bind, upd_same] using ih next rest
        · contradiction
      · contradiction
    · contradiction

def follows (f : Fn) := through f (f.length + 1)

def agrees (f : Fn) (x y : End) : Bool :=
  y == x || (follows f x).any (fun v => y == .ret v)

def same (f : Fn) (a b : Block) : Bool :=
  decide (b.id = a.id ∧ b.params = a.params ∧ b.defs = a.defs) && agrees f a.term b.term

def accepts (f g : Fn) : Bool :=
  (decide (g.length = f.length ∧ (defined g).Nodup) && arities g) &&
  (f.zip g).all (fun p => same f p.1 p.2)

theorem transfer (h : agrees f x y = true) :
    y = x ∨ ∃ v, follows f x = some v ∧ y = .ret v := by
  cases hv : follows f x <;> simpa [agrees, hv] using h

-- Other optimizations may have removed unneeded blocks. Check the
-- actual source and destination of this particular shortcut by identity.
def shortcut (f g : Fn) (i : Nat) : Bool :=
  match find f i, find g i with
  | some a, some b => same f a b && !(b.term == a.term)
  | _, _ => false

theorem shortcut_sound (ok : shortcut f g i = true)
    (ha : find f i = some a) (hb : find g i = some b)
    (run : Run f step ρ [] a.term s r s') :
    b.params = a.params ∧ b.defs = a.defs ∧ Run g step ρ [] b.term s r s' := by
  simp only [shortcut, ha, hb, same, Bool.and_eq_true, decide_eq_true_eq,
    Bool.not_eq_true', beq_eq_false_iff_ne] at ok
  obtain ⟨⟨⟨_, pars, defs⟩, h⟩, changed⟩ := ok
  rcases transfer h with eq | ⟨v,hv,eq⟩
  · contradiction
  obtain ⟨rfl,rfl⟩ := through_run hv run
  exact ⟨pars,defs,eq.symm ▸ Run.ret⟩

theorem shape (ok : accepts f g = true) (m : (a, b) ∈ f.zip g) :
    b.id = a.id ∧ b.params = a.params ∧ b.defs = a.defs ∧ agrees f a.term b.term = true := by
  simp only [accepts, Bool.and_eq_true, List.all_eq_true, same, decide_eq_true_eq] at ok
  obtain ⟨⟨h₁, h₂, h₃⟩, h₄⟩ := ok.2 _ m
  exact ⟨h₁, h₂, h₃, h₄⟩

theorem length (ok : accepts f g = true) : g.length = f.length := by
  simp only [accepts, Bool.and_eq_true, decide_eq_true_eq] at ok
  exact ok.1.1.1

theorem entry (ok : accepts f g = true) (head : f.head? = some a) :
    ∃ b, g.head? = some b ∧ (a, b) ∈ f.zip g := by
  have len := length ok
  cases f with
  | nil => contradiction
  | cons x xs =>
    cases g with
    | nil => simp at len
    | cons b bs =>
      simp only [List.head?_cons, Option.some.injEq] at head
      exact ⟨b, rfl, by simp [← head]⟩

theorem lookup (ok : accepts f g = true) (found : find f i = some a) :
    ∃ b, find g i = some b ∧ (a, b) ∈ f.zip g := by
  exact find_zip (length ok) (fun p hp => (shape ok hp).1) found

theorem simulate (ok : accepts f g = true) (run : Run f step ρ ds t s r s') :
    ∀ t', agrees f t t' = true → Run g step ρ ds t' s r s' := by
  induction run with
  | ret =>
    intro t' h
    simp [agrees, follows, through] at h
    subst t'
    exact Run.ret
  | jump found rest ih =>
    intro t' h
    rcases transfer h with rfl | ⟨v, hv, rfl⟩
    · obtain ⟨b, hb, mem⟩ := lookup ok found
      obtain ⟨_, params, defs, term⟩ := shape ok mem
      exact Run.jump hb (by rw [params, defs]; exact ih _ term)
    · obtain ⟨rfl, rfl⟩ := through_run hv (Run.jump found rest)
      exact Run.ret
  | yes holds found rest ih =>
    intro t' h
    simp [agrees, follows, through] at h
    subst t'
    obtain ⟨b, hb, mem⟩ := lookup ok found
    obtain ⟨_, params, defs, term⟩ := shape ok mem
    exact Run.yes holds hb (by rw [params, defs]; exact ih _ term)
  | no fails found rest ih =>
    intro t' h
    simp [agrees, follows, through] at h
    subst t'
    obtain ⟨b, hb, mem⟩ := lookup ok found
    obtain ⟨_, params, defs, term⟩ := shape ok mem
    exact Run.no fails hb (by rw [params, defs]; exact ih _ term)
  | op nc does rest ih =>
    intro t' h
    exact Run.op nc does (ih _ h)
  | call head callee rest ih next =>
    intro t' h
    obtain ⟨b, hb, mem⟩ := entry ok head
    obtain ⟨_, params, defs, term⟩ := shape ok mem
    exact Run.call hb (by rw [params, defs]; exact ih _ term) (next _ h)

theorem sound (ok : accepts f g = true) (run : Returns f step args s r s') :
    Returns g step args s r s' := by
  obtain ⟨a, head, arity, r⟩ := run
  obtain ⟨b, hb, mem⟩ := entry ok head
  obtain ⟨_, params, defs, term⟩ := shape ok mem
  refine ⟨b, hb, params.symm ▸ arity, ?_⟩
  rw [params, defs]
  exact simulate ok r _ term

end tails
