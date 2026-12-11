/-
`accumulateSums` in pub/dartc_optimize/lib/src/accumulators.dart turns a function whose calls
of itself are only returned after adding a value into a loop that carries the sum.
`accepts` admits only that rewrite, and `accepted_returns` proves that whatever the
original returns, with whatever effects its operations have, the loop returns too.
`dart run tool/formal.dart` makes Lean decide `accepts` on what `accumulateSums` writes.
-/
import dartc.optimize.blocks

namespace accumulators
open mir

/-- For a block that returns a value added to a call of the function: the definitions
before the call, the value and the call's arguments. -/
def recursive (f : Fn) (blk : Block) : Option (List (Nat × Op) × Nat × List Nat) :=
  match blk.defs.reverse with
  | (sum, .add l r) :: (c, .call args) :: before =>
    if returned f blk.term = some sum ∧ l ≠ r ∧ (l = c ∨ r = c) then
      some (before.reverse, if l = c then r else l, args)
    else none
  | _ => none

/-- The block that `_accumulate` writes for `blk`, which carries the sum in `s` and
defines `x` last. -/
def expected (f : Fn) (first : Nat) (blk : Block) (s x : Nat) : Block :=
  match recursive f blk with
  | some (before, added, args) =>
    ⟨blk.id, blk.params ++ [s], before ++ [(x, .add s added)], .jump first (args ++ [x])⟩
  | none =>
    match blk.term with
    | .ret v => ⟨blk.id, blk.params ++ [s], blk.defs ++ [(x, .add s v)], .ret x⟩
    | .jump b args => ⟨blk.id, blk.params ++ [s], blk.defs, .jump b (args ++ [s])⟩
    | .branch c y ya n na =>
      ⟨blk.id, blk.params ++ [s], blk.defs, .branch c y (ya ++ [s]) n (na ++ [s])⟩

def sumOf (blk : Block) : Nat := blk.params.getLast?.getD 0

def lastOf (blk : Block) : Nat := (blk.defs.getLast?.map (·.1)).getD 0

/-- `blk'` is the block written for `blk`, with new values at or above `limit`, and the
calls of the function are only the ones the rewrite removes, with an argument for each
parameter. -/
def blockOk (f : Fn) (first : Block) (limit : Nat) (blk blk' : Block) : Bool :=
  blk' == expected f first.id blk (sumOf blk') (lastOf blk') && limit ≤ sumOf blk' &&
    match recursive f blk with
    | some (before, _, args) =>
      noCalls before && args.length == first.params.length && limit ≤ lastOf blk'
    | none =>
      noCalls blk.defs &&
        match blk.term with
        | .ret _ => limit ≤ lastOf blk'
        | _ => true

/-- `g` is what `_accumulate` writes for `f`: an entry that starts the sum at zero, then
each block of `f` in order as `blockOk` requires. -/
def accepts (limit : Nat) (f g : Fn) : Bool :=
  decide (defined g).Nodup && bounded limit f && arities f && frameless f &&
    match f, g with
    | first :: _, entry :: rest =>
      !(f.any (·.id == entry.id)) && decide entry.params.Nodup &&
        entry.params.length == first.params.length && entry.params.all (limit ≤ ·) &&
        (match entry.defs, entry.term with
          | [(z, .lit 0)], .jump b args =>
            limit ≤ z && b == first.id && args == entry.params ++ [z] && !entry.params.contains z
          | _, _ => false) &&
        rest.length == f.length && (f.zip rest).all fun p => blockOk f first limit p.1 p.2
    | _, _ => false

/-- Where an original block's definitions stop being kept as they are: at the call. -/
def cut (f : Fn) (blk : Block) : Nat :=
  match recursive f blk with
  | some (before, _, _) => before.length
  | none => blk.defs.length

/-- An add adds and a literal is its bits. -/
structure Arithmetic (step : Semantics S) : Prop where
  add : ∀ l r ρ s v s', step (.add l r) ρ s v s' ↔ v = ρ l + ρ r ∧ s' = s
  lit : ∀ c ρ s v s', step (.lit c) ρ s v s' ↔ v = c ∧ s' = s

theorem recursive_shape (h : recursive f blk = some (before, added, args)) :
    ∃ c sum l r, blk.defs = before ++ [(c, .call args), (sum, .add l r)] ∧
      returned f blk.term = some sum ∧ l ≠ r ∧ (l = c ∨ r = c) ∧
      added = (if l = c then r else l) := by
  unfold recursive at h
  split at h
  next sum l r c args' before' hr =>
    split at h
    next hc =>
      simp only [Option.some.injEq, Prod.mk.injEq] at h
      obtain ⟨rfl, rfl, rfl⟩ := h
      refine ⟨c, sum, l, r, ?_, hc.1, hc.2.1, hc.2.2, rfl⟩
      have := congrArg List.reverse hr
      simpa using this
    next => simp at h
  next => simp at h

theorem sum_param (h : blk' = expected f first blk s x) : blk'.params = blk.params ++ [s] := by
  subst h; unfold expected; split
  · rfl
  · split <;> rfl

/-- Facts `blockOk` gives about a recursive block and the loop's block for it. -/
theorem shape_recursive (h : blockOk f first limit blk blk' = true)
    (hr : recursive f blk = some (before, added, args)) :
    blk'.id = blk.id ∧ blk'.params = blk.params ++ [sumOf blk'] ∧ limit ≤ sumOf blk' ∧
      blk'.defs = before ++ [(lastOf blk', .add (sumOf blk') added)] ∧
      blk'.term = .jump first.id (args ++ [lastOf blk']) ∧ noCalls before = true ∧
      args.length = first.params.length ∧ limit ≤ lastOf blk' := by
  simp only [blockOk, hr, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at h
  obtain ⟨⟨e, hs⟩, ⟨nc, ar⟩, hx⟩ := h
  generalize sumOf blk' = s at e hs ⊢
  generalize lastOf blk' = x at e hx ⊢
  subst e
  simp only [expected, hr, true_and]
  exact ⟨hs, nc, ar, hx⟩

/-- Facts `blockOk` gives about any other block and the loop's block for it. -/
theorem shape_plain (h : blockOk f first limit blk blk' = true) (hr : recursive f blk = none) :
    blk'.id = blk.id ∧ blk'.params = blk.params ++ [sumOf blk'] ∧ limit ≤ sumOf blk' ∧
      noCalls blk.defs = true ∧
      match blk.term with
      | .ret v => blk'.defs = blk.defs ++ [(lastOf blk', .add (sumOf blk') v)] ∧
          blk'.term = .ret (lastOf blk') ∧ limit ≤ lastOf blk'
      | .jump b args => blk'.defs = blk.defs ∧ blk'.term = .jump b (args ++ [sumOf blk'])
      | .branch c y ya n na => blk'.defs = blk.defs ∧
          blk'.term = .branch c y (ya ++ [sumOf blk']) n (na ++ [sumOf blk']) := by
  simp only [blockOk, hr, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at h
  obtain ⟨⟨e, hs⟩, nc, ht⟩ := h
  generalize sumOf blk' = s at e hs ⊢
  generalize lastOf blk' = x at e ht ⊢
  subst e
  simp only [expected, hr]
  cases hb : blk.term <;> simp_all

theorem shape_params (h : blockOk f first limit blk blk' = true) :
    blk'.id = blk.id ∧ blk'.params = blk.params ++ [sumOf blk'] ∧ limit ≤ sumOf blk' := by
  cases hr : recursive f blk with
  | some x =>
    obtain ⟨before, added, args⟩ := x
    obtain ⟨a, b, c, -⟩ := shape_recursive h hr; exact ⟨a, b, c⟩
  | none => obtain ⟨a, b, c, -⟩ := shape_plain h hr; exact ⟨a, b, c⟩

/-- Below the cut, the loop's block defines what the original does. -/
theorem kept (h : blockOk f first limit blk blk' = true) (hk : k < cut f blk) :
    ∃ (h₁ : k < blk.defs.length) (h₂ : k < blk'.defs.length), blk'.defs[k] = blk.defs[k] := by
  unfold cut at hk
  cases hr : recursive f blk with
  | some x =>
    obtain ⟨before, added, args⟩ := x
    rw [hr] at hk; simp only at hk
    obtain ⟨c, sum, l, r, hd, -⟩ := recursive_shape hr
    obtain ⟨-, -, -, hd', -⟩ := shape_recursive h hr
    refine ⟨by simp [hd]; omega, by simp [hd']; omega, ?_⟩
    simp only [hd, hd', List.getElem_append_left hk]
  | none =>
    rw [hr] at hk; simp only at hk
    obtain ⟨-, -, -, -, ht⟩ := shape_plain h hr
    split at ht <;> obtain ⟨hd', -⟩ := ht <;>
      exact ⟨hk, by simp [hd']; omega, by simp only [hd', List.getElem_append_left hk]⟩

theorem cut_le : cut f blk ≤ blk.defs.length := by
  unfold cut
  cases hr : recursive f blk with
  | some x =>
    obtain ⟨before, added, args⟩ := x
    obtain ⟨c, sum, l, r, hd, -⟩ := recursive_shape hr
    simp [hd]
  | none => simp

/-- What the proof takes from `accepts`, and what it needs of the operations. -/
structure Setting (step : Semantics S) (f rest g : Fn) (first entry : Block) (limit : Nat) :
    Prop where
  arith : Arithmetic step
  loc : Local step
  head : f.head? = some first
  loop : g = entry :: rest
  length : rest.length = f.length
  ok : ∀ p ∈ f.zip rest, blockOk f first limit p.1 p.2 = true
  fresh : ∀ blk ∈ f, blk.id ≠ entry.id
  bound : bounded limit f = true
  arity : arities f = true
  frames : frameless f = true

theorem Setting.lookup (h : Setting step f rest g first entry limit) (found : find f b = some blk) :
    ∃ blk', find g b = some blk' ∧ (blk, blk') ∈ f.zip rest := by
  obtain ⟨blk', h1, h2⟩ := find_zip h.length (fun p hp => (shape_params (h.ok p hp)).1) found
  obtain ⟨hid, hm⟩ := find_id found
  refine ⟨blk', ?_, h2⟩
  rw [h.loop]
  have : (entry.id == b) = false := by
    simp only [beq_eq_false_iff_ne]; intro e; exact h.fresh blk hm (hid.trans e.symm)
  simp only [find, List.find?_cons, this]; exact h1

theorem Setting.okPair (h : Setting step f rest g first entry limit)
    (mem : (blk, blk') ∈ f.zip rest) : blockOk f first limit blk blk' = true := h.ok _ mem

/-- A transfer at the end of a block that is kept as it is. -/
theorem plain_end (hds : [] = blk.defs.drop k) (hk : k ≤ cut f blk) :
    recursive f blk = none ∧ k = blk.defs.length := by
  have hlen : blk.defs.length ≤ k := List.drop_eq_nil_iff.mp hds.symm
  cases hr : recursive f blk with
  | some x =>
    obtain ⟨before, added, args⟩ := x
    obtain ⟨c, sum, l, r, hd, -⟩ := recursive_shape hr
    simp [cut, hr, hd] at hk hlen; omega
  | none => simp [cut, hr] at hk; exact ⟨rfl, by omega⟩

theorem simulate (h : Setting step f rest g first entry limit) (run : Run f step ρ ds t s r s') :
    ∀ blk blk' k ρ' (a : Word), (blk, blk') ∈ f.zip rest → ds = blk.defs.drop k → t = blk.term →
      k ≤ cut f blk → Agree limit ρ ρ' → ρ' (sumOf blk') = a →
      Run g step ρ' (blk'.defs.drop k) blk'.term s (a + r) s' := by
  induction run with
  | @ret ρ v s =>
    intro blk blk' k ρ' a mem hds ht hk agree hsum
    have m := (List.of_mem_zip mem).1
    obtain ⟨-, -, tin⟩ := bounded_block h.bound m
    obtain ⟨hr, hk'⟩ := plain_end hds hk
    obtain ⟨-, -, -, -, hterm⟩ := shape_plain (h.okPair mem) hr
    simp only [← ht] at hterm
    obtain ⟨hd', ht', -⟩ := hterm
    rw [hd', ht', hk', List.drop_left' rfl]
    have hv : ρ' v = ρ v := (agree v (tin v (by simp [← ht, End.inputs]))).symm
    have := Run.op (f := g) (ρ := ρ') (s := s) (x := lastOf blk') (ds := []) (t := .ret (lastOf blk'))
      (o := .add (sumOf blk') v) rfl ((h.arith.add _ _ _ _ _ _).mpr ⟨rfl, rfl⟩) Run.ret
    simpa [upd_same, hsum, hv] using this
  | @jump b blk2 ρ s r s' args found rest ih =>
    intro blk blk' k ρ' a mem hds ht hk agree hsum
    have m := (List.of_mem_zip mem).1
    obtain ⟨-, -, tin⟩ := bounded_block h.bound m
    obtain ⟨hr, hk'⟩ := plain_end hds hk
    obtain ⟨-, -, -, -, hterm⟩ := shape_plain (h.okPair mem) hr
    simp only [← ht] at hterm
    obtain ⟨hd', ht'⟩ := hterm
    rw [hd', ht', hk', List.drop_length]
    obtain ⟨blk2', found', mem2⟩ := h.lookup found
    obtain ⟨-, hp2, hs2⟩ := shape_params (h.okPair mem2)
    have fit := fits_of h.arity m
    simp only [← ht] at fit
    have ain : ∀ i ∈ args, i < limit := fun i hi => tin i (by simp [← ht, End.inputs, hi])
    refine Run.jump found' ?_
    simp only [hp2, List.map_append, List.map_cons, List.map_nil]
    rw [bind_append _ (by simpa using (fit blk2 found).symm)]
    have := ih blk2 blk2' 0 (upd (bind ρ' blk2.params (args.map ρ')) (sumOf blk2') (ρ' (sumOf blk')))
      a mem2 List.drop_zero.symm rfl (Nat.zero_le _)
      (by rw [map_agree agree ain]; exact agree_upd_above (agree_bind agree) hs2)
      (by simp [upd_same, hsum])
    simpa using this
  | @yes ρ y blk2 s r s' c ya n na holds found rest ih =>
    intro blk blk' k ρ' a mem hds ht hk agree hsum
    have m := (List.of_mem_zip mem).1
    obtain ⟨-, -, tin⟩ := bounded_block h.bound m
    obtain ⟨hr, hk'⟩ := plain_end hds hk
    obtain ⟨-, -, -, -, hterm⟩ := shape_plain (h.okPair mem) hr
    simp only [← ht] at hterm
    obtain ⟨hd', ht'⟩ := hterm
    rw [hd', ht', hk', List.drop_length]
    obtain ⟨blk2', found', mem2⟩ := h.lookup found
    obtain ⟨-, hp2, hs2⟩ := shape_params (h.okPair mem2)
    have fit := fits_of h.arity m
    simp only [← ht] at fit
    have ain : ∀ i ∈ ya, i < limit := fun i hi => tin i (by simp [← ht, End.inputs, hi])
    have cin : c < limit := tin c (by simp [← ht, End.inputs])
    refine Run.yes (by rwa [← agree c cin]) found' ?_
    simp only [hp2, List.map_append, List.map_cons, List.map_nil]
    rw [bind_append _ (by simpa using (fit.1 blk2 found).symm)]
    have := ih blk2 blk2' 0 (upd (bind ρ' blk2.params (ya.map ρ')) (sumOf blk2') (ρ' (sumOf blk')))
      a mem2 List.drop_zero.symm rfl (Nat.zero_le _)
      (by rw [map_agree agree ain]; exact agree_upd_above (agree_bind agree) hs2)
      (by simp [upd_same, hsum])
    simpa using this
  | @no ρ n blk2 s r s' c y ya na fails found rest ih =>
    intro blk blk' k ρ' a mem hds ht hk agree hsum
    have m := (List.of_mem_zip mem).1
    obtain ⟨-, -, tin⟩ := bounded_block h.bound m
    obtain ⟨hr, hk'⟩ := plain_end hds hk
    obtain ⟨-, -, -, -, hterm⟩ := shape_plain (h.okPair mem) hr
    simp only [← ht] at hterm
    obtain ⟨hd', ht'⟩ := hterm
    rw [hd', ht', hk', List.drop_length]
    obtain ⟨blk2', found', mem2⟩ := h.lookup found
    obtain ⟨-, hp2, hs2⟩ := shape_params (h.okPair mem2)
    have fit := fits_of h.arity m
    simp only [← ht] at fit
    have ain : ∀ i ∈ na, i < limit := fun i hi => tin i (by simp [← ht, End.inputs, hi])
    have cin : c < limit := tin c (by simp [← ht, End.inputs])
    refine Run.no (by rwa [← agree c cin]) found' ?_
    simp only [hp2, List.map_append, List.map_cons, List.map_nil]
    rw [bind_append _ (by simpa using (fit.2 blk2 found).symm)]
    have := ih blk2 blk2' 0 (upd (bind ρ' blk2.params (na.map ρ')) (sumOf blk2') (ρ' (sumOf blk')))
      a mem2 List.drop_zero.symm rfl (Nat.zero_le _)
      (by rw [map_agree agree ain]; exact agree_upd_above (agree_bind agree) hs2)
      (by simp [upd_same, hsum])
    simpa using this
  | @op o ρ s v s₁ x ds t r s' notCall does rest ih =>
    intro blk blk' k ρ' a mem hds ht hk agree hsum
    have ok := h.okPair mem
    have m := (List.of_mem_zip mem).1
    obtain ⟨-, din, -⟩ := bounded_block h.bound m
    obtain ⟨-, -, hs⟩ := shape_params ok
    have hk' : k < cut f blk := by
      rcases Nat.lt_or_eq_of_le hk with lt | eq
      · exact lt
      exfalso
      cases hr : recursive f blk with
      | some x' =>
        obtain ⟨before, added, args⟩ := x'
        obtain ⟨c, sum, l, r, hd, -⟩ := recursive_shape hr
        simp only [cut, hr] at eq
        rw [hd, eq, List.drop_left' rfl] at hds
        simp only [List.cons.injEq, Prod.mk.injEq] at hds
        rw [hds.1.2] at notCall; simp [Op.isCall] at notCall
      | none =>
        simp only [cut, hr] at eq
        rw [eq, List.drop_length] at hds; simp at hds
    obtain ⟨h1, h2, he⟩ := kept ok hk'
    rw [List.drop_eq_getElem_cons h1, List.cons.injEq] at hds
    obtain ⟨hxo, hds1⟩ := hds
    rw [List.drop_eq_getElem_cons h2, he, ← hxo]
    have xin := din (x, o) (by rw [hxo]; exact List.getElem_mem h1)
    have nf := frameless_mem h.frames m (hxo ▸ List.getElem_mem h1)
    refine Run.op notCall (h.loc _ _ _ _ _ _ nf does fun i hi => agree i (xin.2 i hi)) ?_
    exact ih blk blk' (k + 1) (upd ρ' x v) a mem hds1 ht hk' (agree_upd agree)
      (by rw [upd_other _ (by have := xin.1; omega)]; exact hsum)
  | @call blk0 ρ s v s₁ x ds t r s' args entry callee rest ihc ihr =>
    intro blk blk' k ρ' a mem hds ht hk agree hsum
    have ok := h.okPair mem
    have m := (List.of_mem_zip mem).1
    obtain ⟨-, din, -⟩ := bounded_block h.bound m
    cases hr : recursive f blk with
    | none =>
      exfalso
      obtain ⟨-, -, -, nc, -⟩ := shape_plain ok hr
      have : (x, Op.call args) ∈ blk.defs :=
        List.mem_of_mem_drop (hds ▸ List.mem_cons_self ..)
      simpa [Op.isCall] using noCalls_mem nc this
    | some x' =>
      obtain ⟨before, added, args0⟩ := x'
      obtain ⟨c, sum, l, r0, hd, hret, lr, lrc, hadded⟩ := recursive_shape hr
      obtain ⟨-, -, hs, hd', ht', nc, ar, hx⟩ := shape_recursive ok hr
      have hk' : k = before.length := by
        simp only [cut, hr] at hk
        rcases Nat.lt_or_eq_of_le hk with lt | eq
        · exfalso
          rw [hd, List.drop_append_of_le_length (by omega), List.drop_eq_getElem_cons lt,
            List.cons_append, List.cons.injEq] at hds
          have := noCalls_mem nc (hds.1 ▸ List.getElem_mem lt)
          simp [Op.isCall] at this
        · exact eq
      have callIn := din (c, .call args0) (by simp [hd])
      have addIn := din (sum, .add l r0) (by simp [hd])
      rw [hd, hk', List.drop_left' rfl] at hds
      simp only [List.cons.injEq, Prod.mk.injEq, Op.call.injEq] at hds
      obtain ⟨⟨hxc, hargs⟩, hds1⟩ := hds
      subst hxc hargs hds1
      cases rest with
      | op _ does2 rest2 =>
        obtain ⟨rfl, rfl⟩ := (h.arith.add _ _ _ _ _ _).mp does2
        rw [← ht] at hret
        obtain ⟨rfl, rfl⟩ := returned_run hret rest2
        rw [Option.some.inj (entry.symm.trans h.head)] at callee ihc
        obtain ⟨first', found', mem0⟩ := h.lookup (find_head h.head)
        obtain ⟨-, hp0, hs0⟩ := shape_params (h.okPair mem0)
        have ain : ∀ i ∈ args, i < limit := fun i hi => callIn.2 i (by simpa [Op.inputs] using hi)
        have hA : ρ' added = ρ added := by
          refine (agree added (addIn.2 added ?_)).symm
          simp only [Op.inputs, hadded]; split <;> simp
        rw [hd', ht', hk', List.drop_left' rfl]
        refine Run.op (s := s) rfl ((h.arith.add _ _ _ _ _ _).mpr ⟨rfl, rfl⟩) (Run.jump found' ?_)
        simp only [hp0, List.map_append, List.map_cons, List.map_nil, upd_same]
        rw [bind_append _ (by simp [ar])]
        have agree1 : Agree limit ρ (upd ρ' (lastOf blk') (ρ' (sumOf blk') + ρ' added)) :=
          agree_upd_above agree hx
        have key := ihc first first' 0
          (upd (bind (upd ρ' (lastOf blk') (ρ' (sumOf blk') + ρ' added)) first.params
            (args.map (upd ρ' (lastOf blk') (ρ' (sumOf blk') + ρ' added))))
            (sumOf first') (ρ' (sumOf blk') + ρ' added))
          (a + ρ added) mem0 List.drop_zero.symm rfl (Nat.zero_le _)
          (by rw [map_agree agree1 ain]; exact agree_upd_above (agree_bind agree1) hs0)
          (by simp [upd_same, hsum, hA])
        rw [List.drop_zero] at key
        have sum_eq : a + (upd ρ x v l + upd ρ x v r0) = a + ρ added + v := by
          rw [hadded]
          rcases lrc with e | e
          · have hr0 : r0 ≠ x := fun q => lr (e.trans q.symm)
            subst e
            simp only [↓reduceIte, upd_same, upd_other _ hr0]
            rw [BitVec.add_comm v, BitVec.add_assoc]
          · have hl : l ≠ x := fun q => lr (q.trans e.symm)
            subst e
            simp only [hl, ↓reduceIte, upd_same, upd_other _ hl]
            rw [BitVec.add_assoc]
        rw [sum_eq]; exact key


/-- A function the checker accepts returns what the original returns, with the same
state, for every semantics in which an add adds, a literal is its bits and an operation
reads only its inputs. -/
theorem accepted_returns (arith : Arithmetic step) (loc : Local step)
    (h : accepts limit f g = true) (ret : Returns f step args s r s') :
    Returns g step args s r s' := by
  obtain ⟨first, head, len, run⟩ := ret
  cases f with
  | nil => simp at head
  | cons first0 fs =>
  cases g with
  | nil => simp [accepts] at h
  | cons entry rest =>
  simp only [List.head?_cons, Option.some.injEq] at head
  subst head
  rw [accepts] at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', List.any_eq_false, beq_iff_eq,
    decide_eq_true_eq, List.all_eq_true] at h
  obtain ⟨⟨⟨⟨-, bound⟩, arity⟩, frames⟩, ⟨⟨⟨⟨⟨fresh, nodup⟩, elen⟩, eabove⟩, shape⟩, rlen⟩, ok⟩ := h
  split at shape
  next z b jargs hdefs hterm =>
    simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq, Bool.not_eq_true'] at shape
    obtain ⟨⟨⟨zabove, rfl⟩, rfl⟩, znot⟩ := shape
    replace znot : z ∉ entry.params := by simpa using znot
    have hs : Setting step (first0 :: fs) rest (entry :: rest) first0 entry limit :=
      ⟨arith, loc, rfl, rfl, rlen, ok, fun blk m e => fresh blk m e, bound, arity, frames⟩
    obtain ⟨first', found', mem0⟩ := hs.lookup (find_head (f := first0 :: fs) rfl)
    obtain ⟨-, hp0, hs0⟩ := shape_params (hs.okPair mem0)
    refine ⟨entry, rfl, by omega, ?_⟩
    rw [hdefs, hterm]
    refine Run.op (s := s) rfl ((arith.lit _ _ _ _ _).mpr ⟨rfl, rfl⟩) (Run.jump found' ?_)
    have reads : entry.params.map (upd (bind (fun _ => 0) entry.params args) z 0#64) = args := by
      rw [List.map_congr_left fun x m => upd_other _ (fun e => znot (by rw [← e]; exact m))]
      exact bind_reads _ nodup (by omega)
    simp only [hp0, List.map_append, List.map_cons, List.map_nil, upd_same]
    rw [reads, bind_append _ (by omega)]
    have := simulate hs run first0 first' 0
      (upd (bind (upd (bind (fun _ => 0) entry.params args) z 0#64) first0.params args) (sumOf first') 0#64)
      0#64 mem0 List.drop_zero.symm rfl (Nat.zero_le _)
      (agree_upd_above (agree_bind (agree_upd_above (agree_bind_above (vs := args) _ eabove) zabove)) hs0)
      (upd_same _ _ _)
    simpa using this
  next => simp at shape

end accumulators
