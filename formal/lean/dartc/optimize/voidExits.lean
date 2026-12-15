import dartc.optimize.blocks

namespace voidExits
open mir

abbrev Def := Nat × Op

-- The exit service (0) never returns to this command. The two writers
-- (1 and 2) may have effects. A call (3) names the supplied MIR body.
structure Effects (body : Fn) (step : Semantics S) : Prop where
  literal : ∀ {ρ s v s'}, step (.lit 0) ρ s v s' → v = 0 ∧ s' = s
  stop : ∀ {xs ρ s v s'}, step (.other 0 xs) ρ s v s' → False
  write : ∀ {k xs ρ s v s'}, (k = 1 ∨ k = 2) → step (.other k xs) ρ s v s' → v = 0
  invoke : ∀ {xs ρ s v s'}, step (.other 3 xs) ρ s v s' →
    Returns body step (xs.map ρ) s v s'

def finishes (ds : List Def) : End → Bool
  | .ret x => match ds.getLast? with
    | some (i, .lit n) => decide (i = x ∧ n = 0)
    | some (i, .other k _) => decide (i = x ∧ k = 0)
    | _ => false
  | _ => true

def checked (f : Fn) := f.all fun b => finishes b.defs b.term

theorem suffix (h : finishes (d :: ds) t = true) (p : ds ≠ []) :
    finishes ds t = true := by
  cases t <;> simp only [finishes, List.getLast?_cons_of_ne_nil p] at h ⊢ <;> exact h

theorem block (ok : checked f = true) (h : find f i = some b) :
    finishes b.defs b.term = true :=
  List.all_eq_true.mp ok b (find_id h).2

theorem completion (law : Effects body step) (ok : checked body = true)
    (run : Run body step ρ ds t s r s') (h : finishes ds t = true) :
    r = 0 := by
  induction run with
  | ret => simp [finishes] at h
  | jump found _ ih => exact ih (block ok found)
  | yes _ found _ ih => exact ih (block ok found)
  | no _ found _ ih => exact ih (block ok found)
  | @op op _ _ _ _ x ds t _ _ _ does rest ih =>
    cases ds with
    | cons => exact ih (suffix h (by simp))
    | nil =>
      cases t with
      | jump | branch => exact ih rfl
      | ret =>
        cases rest
        cases op <;> simp [finishes] at h
        · obtain ⟨rfl,rfl⟩ := h
          rw [upd_same]
          exact (law.literal does).1
        · obtain ⟨_,rfl⟩ := h
          exact False.elim (law.stop does)
  | @call _ _ _ _ _ _ ds t _ _ _ _ _ _ _ ih =>
    cases ds with
    | cons => exact ih (suffix h (by simp))
    | nil =>
      cases t with
      | jump | branch => exact ih rfl
      | ret => simp [finishes] at h

def direct : List Def → End → Bool
  | [(i,.lit n)], .ret j => decide (i = j ∧ n = 0)
  | _, _ => false

def discards (f : Fn) (ds : List Def) (t : End) : Bool :=
  match ds,t with
  | [], .jump i _ => (find f i).any fun b => direct b.defs b.term
  | _, _ => direct ds t

theorem direct_run (law : Effects body step) (h : direct ds t = true)
    (run : Run f step ρ ds t s r s') : r = 0 ∧ s' = s := by
  unfold direct at h
  split at h
  · obtain ⟨rfl,rfl⟩ := of_decide_eq_true h
    cases run with
    | op _ does rest =>
      cases rest
      rw [upd_same]
      exact law.literal does
  · contradiction

theorem discards_run (law : Effects body step) (h : discards f ds t = true)
    (run : Run f step ρ ds t s r s') : r = 0 ∧ s' = s := by
  unfold discards at h
  split at h
  · cases run with
    | jump found rest =>
      rw [found] at h
      exact direct_run law h rest
  · exact direct_run law h run

def known (body : Fn) : Op → Bool
  | .other k _ => decide (k = 1 ∨ k = 2) || (k == 3 && checked body)
  | _ => false

theorem value (law : Effects body step) (h : known body op = true)
    (does : step op ρ s v s') : v = 0 := by
  cases op <;> simp [known] at h
  rcases h with writer | ⟨rfl,ok⟩
  · exact law.write writer does
  · obtain ⟨b,hb,_,run⟩ := law.invoke does
    exact completion law ok run (block ok (find_head hb))

-- Match every operation and argument in order. Only the final call may
-- cut off its old continuation, which must solely produce a null result.
def chain (f body : Fn) : List Def → End → List Def → End → Bool
  | [], t, [], u => decide (t = u)
  | d::ds,t,e::es,u => decide (d = e) &&
    ((known body d.2 && discards f ds t && decide (es = [] ∧ u = .ret d.1)) ||
      chain f body ds t es u)
  | _,_,_,_ => false

def present (g : Fn) : End → Bool
  | .ret _ => true
  | .jump i _ => (find g i).isSome
  | .branch _ i _ j _ => (find g i).isSome && (find g j).isSome

def related (f g body : Fn) (a b : Block) : Bool :=
  decide (a.params = b.params) && chain f body a.defs a.term b.defs b.term && present g b.term

def accepts (f g body : Fn) : Bool :=
  (match f.head?, g.head? with
  | some a,some b => related f g body a b
  | _,_ => false) &&
  g.all fun b => (find f b.id).any fun a => related f g body a b

theorem entry (ok : accepts f g body = true) (h : f.head? = some a) :
    ∃ b, g.head? = some b ∧ a.params = b.params ∧
       chain f body a.defs a.term b.defs b.term = true ∧ present g b.term = true := by
  cases hg : g.head? <;> simp [accepts, h, hg, related] at ok
  exact ⟨_, rfl, ok.1.1.1, ok.1.1.2, ok.1.2⟩

theorem next (ok : accepts f g body = true) (h : find f i = some a)
    (p : (find g i).isSome = true) :
    ∃ b, find g i = some b ∧ a.params = b.params ∧
       chain f body a.defs a.term b.defs b.term = true ∧ present g b.term = true := by
  obtain ⟨b,hb⟩ := Option.isSome_iff_exists.mp p
  obtain ⟨id,mem⟩ := find_id hb
  have m := List.all_eq_true.mp (Bool.and_eq_true_iff.mp ok).2 b mem
  simp only [id, h, Option.any_some, related, Bool.and_eq_true, decide_eq_true_eq] at m
  exact ⟨_, hb, m.1.1, m.1.2, m.2⟩

theorem simulate (law : Effects body step) (ok : accepts f g body = true)
    (run : Run f step ρ ds t s r s') :
    ∀ es u, chain f body ds t es u = true → present g u = true →
      Run g step ρ es u s r s' := by
  induction run with
  | ret =>
    intro es u h _
    cases es <;> simp [chain] at h
    subst u
    exact Run.ret
  | jump found _ ih =>
    intro es u h p
    cases es <;> simp [chain] at h
    subst u
    obtain ⟨b,hb,eq,ops,live⟩ := next ok found p
    exact Run.jump hb (by rw [← eq]; exact ih _ _ ops live)
  | yes holds found _ ih =>
    intro es u h p
    cases es <;> simp [chain] at h
    subst u
    obtain ⟨b,hb,eq,ops,live⟩ := next ok found (Bool.and_eq_true_iff.mp p).1
    exact Run.yes holds hb (by rw [← eq]; exact ih _ _ ops live)
  | no fails found _ ih =>
    intro es u h p
    cases es <;> simp [chain] at h
    subst u
    obtain ⟨b,hb,eq,ops,live⟩ := next ok found (Bool.and_eq_true_iff.mp p).2
    exact Run.no fails hb (by rw [← eq]; exact ih _ _ ops live)
  | @op op env _ _ state x _ _ _ _ nc does rest ih =>
    intro es u h p
    cases es <;> simp only [chain, Bool.and_eq_true, decide_eq_true_eq,
      Bool.or_eq_true] at h
    · contradiction
    obtain ⟨rfl, ⟨⟨knownOp,discard⟩,rfl,rfl⟩ | tail⟩ := h
    · obtain ⟨rfl,rfl⟩ := discards_run law discard rest
      obtain rfl := value law knownOp does
      exact Run.op nc does (by simpa only [upd_same] using
        (Run.ret (f := g) (step := step) (ρ := upd env x 0) (v := x)))
    · exact Run.op nc does (ih _ _ tail p)
  | call head _ _ ih cont =>
    intro es u h p
    cases es <;> simp [chain,known] at h
    obtain ⟨rfl,tail⟩ := h
    obtain ⟨b,hb,eq,ops,live⟩ := entry ok head
    exact Run.call hb (by rw [← eq]; exact ih _ _ ops live) (cont _ _ tail p)

theorem sound (law : Effects body step) (ok : accepts f g body = true)
    (run : Returns f step args s r s') : Returns g step args s r s' := by
  obtain ⟨a,ha,n,runs⟩ := run
  obtain ⟨b,hb,eq,ops,live⟩ := entry ok ha
  refine ⟨b,hb,eq ▸ n,?_⟩
  rw [← eq]
  exact simulate law ok runs _ _ ops live

-- Unlinked, single-instruction transfers. Both preserve the caller's
-- return address. Link displacement and its range are checked separately.
def transfer (arm : Bool) (atByte : Nat) (image : List Nat) : Bool :=
  decide ((atByte, image) = if arm then (0, [0,0,0,0x14]) else (1, [0xe9,0,0,0,0]))

theorem transfer_sound (ok : transfer arm atByte image = true) :
    (arm = true ∧ atByte = 0 ∧ image.length = 4 ∧ image[3]? = some 0x14) ∨
    (arm = false ∧ atByte = 1 ∧ image.length = 5 ∧ image[0]? = some 0xe9) := by
  cases arm <;> simp [transfer] at ok <;> obtain ⟨rfl,rfl⟩ := ok <;> decide

end voidExits
