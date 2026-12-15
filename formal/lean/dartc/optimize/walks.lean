import dartc.optimize.blocks

namespace walks
open mir

abbrev Def := Nat × Op

/-- Match the surviving operations one for one. A self call is legal
only in tail position, with no storage borrowed from this invocation. -/
def matchesBody (limit first : Nat) :
    List Def → End → List Def → End → Bool
  | [], t, ys, u => decide (ys = [] ∧ u = t ∧ ∀ x ∈ t.inputs, x < limit)
  | (x, o) :: ds, t, ys, u =>
    decide (o.isFrame = false ∧ ∀ i ∈ o.inputs, i < limit) &&
    if o.isCall then
      match o with
      | .call args => decide (ds = [] ∧ t = .ret x ∧ ys = [] ∧ u = .jump first args)
      | _ => false
    else
      match ys with
      | [] => false
      | d :: rest => decide (d = (x, o)) && matchesBody limit first ds t rest u

def covers (limit first : Nat) (f g : Fn) : Bool :=
  f.all fun b =>
    match find g b.id with
    | none => false
    | some c => decide (c.params = b.params) && matchesBody limit first b.defs b.term c.defs c.term

def accepts (limit : Nat) (f g : Fn) : Bool :=
  match f.head?, g.head? with
  | some a, some b =>
    decide (b.params.Nodup ∧ b.params.length = a.params.length ∧
      (∀ x ∈ b.params, limit ≤ x) ∧ b.defs = [] ∧ b.term = .jump a.id b.params) &&
    covers limit a.id f g
  | _, _ => false

theorem lookup (ok : covers limit first f g = true) (found : find f i = some b) :
    ∃ c, find g i = some c ∧ c.params = b.params ∧
      matchesBody limit first b.defs b.term c.defs c.term = true := by
  obtain ⟨id, member⟩ := find_id found
  have h := List.all_eq_true.mp ok b member
  rw [id] at h
  split at h
  · contradiction
  · rename_i c hit
    exact ⟨c, hit, of_decide_eq_true (Bool.and_eq_true_iff.mp h).1, (Bool.and_eq_true_iff.mp h).2⟩

theorem sameArgs {l : List Nat} (h : Agree limit ρ ρ') (bound : ∀ x ∈ l, x < limit) :
    l.map ρ = l.map ρ' := List.map_congr_left fun x m => h x (bound x m)

theorem simulate (ok : covers limit first.id f g = true)
    (head : f.head? = some first) (localStep : Local step)
    (run : Run f step ρ ds t s r s') :
    ∀ ρ' ys u, Agree limit ρ ρ' → matchesBody limit first.id ds t ys u = true →
      Run g step ρ' ys u s r s' := by
  induction run with
  | ret =>
    intro e ys u h eq
    obtain ⟨rfl,rfl,bound⟩ := of_decide_eq_true eq
    rw [h _ (bound _ (by simp [End.inputs]))]
    exact Run.ret
  | @jump i b ρ t x y args found _ ih =>
    intro e ys u h eq
    obtain ⟨rfl,rfl,bound⟩ := of_decide_eq_true eq
    obtain ⟨c, hit, params, body⟩ := lookup ok found
    refine Run.jump hit ?_
    rw [params, ← sameArgs (l := args) h bound]
    exact ih _ _ _ (agree_bind h) body
  | @yes ρ i b s r s' test args j other nz found _ ih =>
    intro e ys u h eq
    obtain ⟨rfl,rfl,bound⟩ := of_decide_eq_true eq
    obtain ⟨c, hit, params, body⟩ := lookup ok found
    refine Run.yes (by rw [← h test (bound _ (by simp [End.inputs]))]; exact nz) hit ?_
    rw [params, ← sameArgs (l := args) h (fun x hx => bound x (by simp [End.inputs, hx]))]
    exact ih _ _ _ (agree_bind h) body
  | @no ρ i b s r s' test j other args z found _ ih =>
    intro e ys u h eq
    obtain ⟨rfl,rfl,bound⟩ := of_decide_eq_true eq
    obtain ⟨c, hit, params, body⟩ := lookup ok found
    refine Run.no (by rw [← h test (bound _ (by simp [End.inputs]))]; exact z) hit ?_
    rw [params, ← sameArgs (l := args) h (fun x hx => bound x (by simp [End.inputs, hx]))]
    exact ih _ _ _ (agree_bind h) body
  | op nc does _ ih =>
    intro e ys u h eq
    rw [matchesBody.eq_def] at eq
    simp only [nc, Bool.false_eq_true, ↓reduceIte, Bool.and_eq_true, decide_eq_true_eq] at eq
    obtain ⟨⟨frame, bound⟩, eq⟩ := eq
    cases ys with
    | nil => contradiction
    | cons d rest =>
      simp only [Bool.and_eq_true, decide_eq_true_eq] at eq
      obtain ⟨rfl, body⟩ := eq
      exact Run.op nc (localStep _ _ _ _ _ _ frame does (fun x m => h x (bound x m)))
        (ih _ _ _ (agree_upd h) body)
  | @call b ρ s v mid x ds t r s' args entry callee rest ih _ =>
    intro e ys u h eq
    simp only [matchesBody, Op.isCall, Op.isFrame, Op.inputs, ↓reduceIte,
      Bool.and_eq_true, decide_eq_true_eq] at eq
    obtain ⟨⟨_, bound⟩, rfl, rfl, rfl, rfl⟩ := eq
    rw [head] at entry
    cases entry
    cases rest
    obtain ⟨c, hit, params, body⟩ := lookup ok (find_head head)
    refine Run.jump hit ?_
    rw [params, ← sameArgs (l := args) h bound, upd_same]
    exact ih _ _ _ (agree_bind h) body

theorem sound (ok : accepts limit f g = true) (loc : Local step)
    (run : Returns f step args s r s') : Returns g step args s r s' := by
  obtain ⟨a, head, len, run⟩ := run
  unfold accepts at ok
  rw [head] at ok
  cases entry : g.head? with
  | none => simp [entry] at ok
  | some b =>
    simp only [entry, Bool.and_eq_true, decide_eq_true_eq] at ok
    obtain ⟨⟨uniq, arity, above, defs, term⟩, cover⟩ := ok
    obtain ⟨c, hit, params, body⟩ := lookup cover (find_head head)
    refine ⟨b, entry, by omega, ?_⟩
    rw [defs, term]
    refine Run.jump hit ?_
    rw [params, bind_reads _ uniq (by omega)]
    exact simulate cover head loc run _ _ _ (agree_bind (agree_bind_above _ above)) body

end walks
