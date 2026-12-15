import dartc.optimize.counts

namespace multiples
open mir

-- A row writes the proper multiples of its index. The logical mark
-- at a column is the union of all earlier rows, including skipped ones.
def row (i k : Nat) := ∃ m, 2 ≤ m ∧ k = i * m
def covered (i k : Nat) := ∃ j, 2 ≤ j ∧ j < i ∧ row j k

theorem blank (k : Nat) : ¬ covered 2 k := by
  rintro ⟨_, _, _, _⟩
  omega

theorem insert (i k : Nat) (lo : 2 ≤ i) :
    covered (i+1) k ↔ covered i k ∨ row i k := by
  constructor
  · rintro ⟨j, l, u, r⟩
    by_cases h : j = i
    · exact .inr (h ▸ r)
    exact .inl ⟨j,l,by omega,r⟩
  · rintro (⟨j,l,u,r⟩ | r)
    · exact ⟨j,l,by omega,r⟩
    exact ⟨i,lo,by omega,r⟩

-- A row omitted on a nonzero scan does not change a single column.
theorem skip (marked : covered i i) (k : Nat) :
    covered (i+1) k ↔ covered i k := by
  obtain ⟨j,l,u,m,mlo,eq⟩ := marked
  rw [insert i k (by omega)]
  refine or_iff_left_of_imp ?_
  rintro ⟨n,nlo,rfl⟩
  refine ⟨j,l,u,m*n,?_,by rw [eq, Nat.mul_assoc]⟩
  exact Nat.le_trans mlo (Nat.le_mul_of_pos_right _ (by omega))

theorem scan (lo : i ≤ hit) (seen : ∀ j, i ≤ j → j < hit → covered i j) (k : Nat) :
    covered hit k ↔ covered i k := by
  induction lo with
  | refl => exact Iff.rfl
  | @step n h ih =>
    have ih' := ih (fun j a b => seen j a (by omega))
    have old := seen n h (by omega)
    obtain ⟨j,l,u,r⟩ := old
    have mark : covered n n := ⟨j,l,Nat.lt_of_lt_of_le u h,r⟩
    exact (skip mark k).trans ih'

def step (i : Nat) := if i = 2 then i else i + i
def reduced (i k : Nat) := ∃ t, k = i*i + step i * t

theorem subset (lo : 2 ≤ i) (h : reduced i k) : row i k := by
  obtain ⟨t,rfl⟩ := h
  unfold step
  split
  · exact ⟨i+t, by omega, (Nat.mul_add ..).symm⟩
  exact ⟨i+(t+t),by omega,by rw [Nat.add_mul,Nat.mul_add,Nat.mul_add]⟩

theorem evenProduct (lo : 2 ≤ i) (hi : 2 ≤ m) (odd : (m-i)%2 = 1)
    (le : i ≤ m) : row 2 (i*m) := by
  have lower := Nat.mul_le_mul lo hi
  have mod2 : i*m % 2 = 0 := by
    rw [Nat.mul_mod]
    rcases show i%2 = 0 ∨ i%2 = 1 by omega with a|a
    · simp [a]
    have b : m%2 = 0 := by omega
    simp [b]
  exact ⟨i*m/2,by omega,by omega⟩

-- Below the diagonal swap the factors. Above it, every other
-- product is already in row two. No bit outside the row is set.
theorem diagonal (lo : 2 ≤ i) (k : Nat) :
    covered (i+1) k ↔ covered i k ∨ reduced i k := by
  rw [insert i k lo]
  constructor
  · rintro (h|⟨m,h,rfl⟩)
    · exact .inl h
    by_cases prev : m < i
    · exact .inl ⟨m,h,prev,i,lo,Nat.mul_comm ..⟩
    by_cases first : i = 2
    · right
      refine ⟨m-i,?_⟩
      simp only [step, first, ↓reduceIte]
      rw [← Nat.mul_add,Nat.add_sub_of_le (by omega)]
    by_cases odd : (m-i)%2 = 1
    · exact .inl ⟨2,by decide,by omega,evenProduct lo h odd (by omega)⟩
    right
    let t := (m-i)/2
    have eq : m = i+(t+t) := by unfold t; omega
    refine ⟨t,?_⟩
    simp only [step, first, ↓reduceIte]
    rw [Nat.add_mul,← Nat.mul_add,← Nat.mul_add,← eq]
  exact Or.imp_right (subset lo)

-- Every later square exceeds the same inclusive limit. This allows
-- the existing suffix counter to consume the rest with no writes.
theorem suffix (lo : 2 ≤ i) (done : limit < i*i)
    (le : i ≤ j) (bound : k ≤ limit) : covered j k ↔ covered i k := by
  induction le with
  | refl => exact Iff.rfl
  | @step j ge ih =>
    rw [diagonal (Nat.le_trans lo ge), ih]
    refine or_iff_left ?_
    rintro ⟨t,eq⟩
    have := Nat.mul_le_mul ge ge
    omega

-- A successful packed byte slice has at most 2^36 logical positions.
theorem square (hi : limit < 2^36) (i : Nat) :
    (i ≤ 0x7fffffff → i*i < 2^63) ∧ (0x7fffffff < i → limit < i*i) := by
  constructor
  · intro h
    have := Nat.mul_le_mul h h
    omega
  intro h
  have := Nat.mul_le_mul (show 2147483648 ≤ i by omega) (show 2147483648 ≤ i by omega)
  omega

theorem stepWord (lo : 2 ≤ i) (hi : i ≤ 2^36) :
    0 < step i ∧ step i < 2^63 ∧
    i+i - ((if i = 2 then 1 else 0) + (if i = 2 then 1 else 0)) = step i := by
  unfold step
  split <;> omega

open bounds

structure Rows where
  array : Nat
  length : Nat
  last : Nat
  initial : Nat
  head : Nat
  cursor : Nat
  hit : Nat
  source : Nat
  gate : Nat
  start : Nat
  condition : Nat
  fill : Nat
  mark : Nat
  join : Nat
  args : List Nat
  back : Nat

def oldTest (r : Rows) (y : Nat) (ys : List Nat) : Block :=
  ⟨r.gate, [r.start], [(r.condition,.other 0 [r.last,r.start])],
    .branch r.condition y ys r.fill []⟩

def oldFill (r : Rows) : Block :=
  ⟨r.fill, [], [(r.mark,.other 54 [r.array,r.start,r.last,r.hit])],.jump r.join r.args⟩

-- The only two predecessors of a header are the fresh allocation
-- and the end of the preceding row. The join just rejoins a diamond.
def pair (f : Fn) (a b dest : Nat) : Bool :=
  match (f.filter (fun t => dest ∈ scan.successors t.term)).map Block.id with
  | [x,y] => (a == x && b == y) || (a == y && b == x)
  | _ => false

def stationary (r : Rows) (f : Fn) : Bool :=
  let s : Size := ⟨r.length, some r.last⟩
  once f s && pair f r.initial r.back r.head && pair f r.gate r.fill r.join &&
  match f.head?, find f r.initial, find f r.head, find f r.source, find f r.back with
  | some e, some ⟨_,_,ds,.jump h xs⟩, some ⟨_,ps,body,.branch c _ _ path _⟩,
      some ⟨_,_,defs,.jump g [v]⟩, some ⟨_,_,_,.jump j _⟩ =>
    validSize s e && counts.unique f r.gate r.head path f.length &&
    scan.sole f r.source r.gate && scan.sole f r.gate r.fill &&
    decide (h = r.head ∧ j = r.head ∧ g = r.gate ∧ r.cursor ∈ ps ∧
      (r.array,.other 32 [r.length]) ∈ ds ∧ (source r.cursor ps xs,.lit 2) ∈ ds ∧
      (r.hit = r.cursor ∨ (r.hit,.other 44 [r.array,r.cursor,r.length]) ∈ body) ∧
      (c,.other 0 [r.last,r.hit]) ∈ body ∧ (v,.add r.hit r.hit) ∈ defs)
  | _,_,_,_,_ => false

def passive (a : Nat) (op : Op) : Bool :=
  if a ∉ op.inputs then true else
  match op with
  | .other 36 [x,_] | .other 44 [x,_,_] | .other 52 [x,_,_] => x == a
  | _ => false

def confined (r : Rows) (f : Fn) : Bool :=
  scan.usesOnlyBranch f r.gate r.condition &&
  f.all fun b => decide (r.array ∉ b.term.inputs) &&
    b.defs.all fun d => d.1 == r.mark || passive r.array d.2

theorem exclusive (ok : confined r f = true) (m : b ∈ f)
    (d : (i,op) ∈ b.defs) (use : r.array ∈ op.inputs) :
    i = r.mark ∨ (∃ x, op = .other 36 [r.array,x]) ∨
    (∃ x y, op = .other 44 [r.array,x,y]) ∨ (∃ x y, op = .other 52 [r.array,x,y]) := by
  have rules := (Bool.and_eq_true_iff.mp ok).2
  have allowed := List.all_eq_true.mp (Bool.and_eq_true_iff.mp (List.all_eq_true.mp rules b m)).2 _ d
  rcases Bool.or_eq_true_iff.mp allowed with h|h
  · exact .inl (beq_iff_eq.mp h)
  right
  simp only [passive,use,not_true_eq_false,↓reduceIte] at h
  split at h <;> simp_all

def advances (r : Rows) (f : Fn) : Bool :=
  match scan.reach f r.head scan.Expr.input r.join r.args f.length with
  | none => false
  | some syms => counts.increment r.hit (syms r.cursor)

theorem advanced (ok : advances r f = true) (ρ : Env) :
    ∃ b τ, scan.ToHeader f r.head ρ r.join r.args b τ ∧ τ r.cursor = ρ r.hit + 1 := by
  unfold advances at ok
  split at ok
  · contradiction
  rename_i syms reach
  obtain ⟨b,σ,p,_,agrees⟩ := scan.reached reach (ρ := ρ) (σ := ρ) (fun _ => rfl)
  exact ⟨b,σ,p,(agrees r.cursor).trans (counts.incValue ok ρ)⟩

-- Reconstruct the new blocks using only the original identifiers,
-- the two fresh name supplies and the already checked suffix exit.
def edit (r : Rows) (safe v y : Nat) (ys : List Nat) (b : Block) : Fn :=
  if b.id = r.gate then
    [⟨r.gate,[r.start],[(v,.lit 0x7fffffff),(v+1,.other 0 [v,r.hit])],.branch (v+1) y ys safe []⟩,
     ⟨safe,[],[(v+2,.other 12 [r.hit,r.hit]),(r.condition,.other 0 [r.last,v+2])],
       .branch r.condition y ys r.fill []⟩]
  else if b.id = r.fill then
    [⟨r.fill,[],[(v+3,.lit 2),(v+4,.other 4 [r.hit,v+3]),(v+5,.add (v+4) (v+4)),
      (v+6,.other 8 [r.start,v+5]),(r.mark,.other 54 [r.array,v+2,r.last,v+6])],
      .jump r.join r.args⟩]
  else [b]

def check (r : Rows) (f counted target : Fn) (safe v y : Nat) (ys : List Nat) : Bool :=
  (shape f && shape counted && shape target && bounded v counted &&
   stationary r f && confined r f && advances r f) &&
  decide (find f r.gate = some (oldTest r r.join r.args) ∧
    find f r.fill = some (oldFill r) ∧ find counted r.fill = some (oldFill r) ∧
    find counted r.gate = some (oldTest r y ys) ∧ safe ∉ counted.map Block.id ∧
    target = counted.flatMap (edit r safe v y ys))

theorem checked {safe : Nat} (ok : check r f counted target safe v y ys = true) (ρ : Env)
    (lo : 2 ≤ i) (k : Nat) :
    stationary r f = true ∧ confined r f = true ∧
    find f r.gate = some (oldTest r r.join r.args) ∧ find f r.fill = some (oldFill r) ∧
    target = counted.flatMap (edit r safe v y ys) ∧
    (∃ b τ, scan.ToHeader f r.head ρ r.join r.args b τ ∧ τ r.cursor = ρ r.hit + 1) ∧
    (covered (i+1) k ↔ covered i k ∨ reduced i k) := by
  simp only [check,Bool.and_eq_true,decide_eq_true_eq] at ok
  obtain ⟨⟨⟨⟨_,stable⟩,fixed⟩,progress⟩,gate,fill,_,_,_,output⟩ := ok
  exact ⟨stable,fixed,gate,fill,output,advanced progress ρ,diagonal lo k⟩

end multiples
