import dartc.optimize.scans

namespace counts
open mir bytes

-- In a binary word each column of the product counts a prefix.
def total (w : Word) := w >>> 56
def digits (w : Word) :=
  lane w 0 + lane w 1 + lane w 2 + lane w 3 +
  lane w 4 + lane w 5 + lane w 6 + lane w 7

def narrow (w : Word) := w &&& 0xf0f0f0f0f0f0f0f0 = 0

theorem prefix_sum (w : Word) (ok : binary w) :
    narrow (w * ones) ∧ total (w * ones) = digits w := by
  unfold binary ones at ok
  unfold narrow total digits lane ones
  bv_decide

-- Even adding eight such products cannot carry into another column.
theorem combine {a b c d e f g h : Word}
    (ha : narrow a) (hb : narrow b) (hc : narrow c) (hd : narrow d)
    (he : narrow e) (hf : narrow f) (hg : narrow g) (hh : narrow h) :
    total (a+b+c+d+e+f+g+h) =
    total a + total b + total c + total d + total e + total f + total g + total h := by
  unfold narrow at *
  unfold total
  bv_decide

theorem batch {a b c d e f g h : Word}
    (ha : binary a) (hb : binary b) (hc : binary c) (hd : binary d)
    (he : binary e) (hf : binary f) (hg : binary g) (hh : binary h) :
    total ((a+b+c+d+e+f+g+h)*ones) =
    digits a + digits b + digits c + digits d + digits e + digits f + digits g + digits h := by
  obtain ⟨na, ea⟩ := prefix_sum _ ha
  obtain ⟨nb, eb⟩ := prefix_sum _ hb
  obtain ⟨nc, ec⟩ := prefix_sum _ hc
  obtain ⟨nd, ed⟩ := prefix_sum _ hd
  obtain ⟨ne, ee⟩ := prefix_sum _ he
  obtain ⟨nf, ef⟩ := prefix_sum _ hf
  obtain ⟨ng, eg⟩ := prefix_sum _ hg
  obtain ⟨nh, eh⟩ := prefix_sum _ hh
  simp only [BitVec.add_mul]
  rw [combine na nb nc nd ne nf ng nh, ea, eb, ec, ed, ee, ef, eg, eh]


-- The gate compares an invariant with either the hit or twice the hit.
-- The immutable suffix is consumed in increasing index order.
def key (twice : Bool) (i : Int) := if twice then i+i else i

theorem monotone (m : Bool) (i j bound : Word) (lo : 0 ≤ i.toInt)
    (next : i.toInt ≤ j.toInt) (hi : j.toInt < 2^62)
    (test : bound.toInt < (if m then i+i else i).toInt) :
    bound.toInt < (if m then j+j else j).toInt := by
  cases m
  · simp at test ⊢; omega
  · simp only [↓reduceIte] at test ⊢
    rw [BitVec.toInt_add_of_not_saddOverflow (by simp [BitVec.saddOverflow]; omega)] at test
    rw [BitVec.toInt_add_of_not_saddOverflow (by simp [BitVec.saddOverflow]; omega)]
    omega

inductive Suffix (twice : Bool) (cut : Int) : Int → List Word → Word → Word → Prop
  | finish : Suffix twice cut i [] s s
  | hit : cut < key twice i → Suffix twice cut (i+1) xs (s+1) r →
      Suffix twice cut i (0::xs) s r
  | skip : Suffix twice cut (i+1) xs s r → Suffix twice cut i (1::xs) s r

def zeros (xs : List Word) : Word := BitVec.ofNat 64 xs.length - xs.sum

theorem suffix (test : cut < key twice i) (bits : ∀ x ∈ xs, x = (0 : Word) ∨ x = 1) (s : Word) :
    Suffix twice cut i xs s (s + zeros xs) := by
  induction xs generalizing i s with
  | nil => simp [zeros]; exact .finish
  | cons x xs ih =>
    have next : cut < key twice (i+1) := by
      unfold key at *
      split at test <;> rename_i c <;> simp [c] <;> omega
    have rest := ih next (fun y m => bits y (.tail _ m))
    rcases bits x (.head _) with rfl|rfl
    · have eq : s + zeros (0::xs) = s+1 + zeros xs := by
        simp only [zeros,List.length_cons,List.sum_cons,BitVec.ofNat_add]
        bv_decide
      rw [eq]; exact .hit test (rest _)
    · have eq : s + zeros (1::xs) = s + zeros xs := by
        simp only [zeros,List.length_cons,List.sum_cons,BitVec.ofNat_add]
        bv_decide
      rw [eq]; exact .skip (rest _)

def access (n : Nat) : Nat → List (Nat × Nat) → Bool
  | j, [] => j == n
  | j, (i,w)::xs => decide (j = i ∧ i+w ≤ n ∧ (w = 1 ∨ w = 8)) && access n (j+w) xs

theorem extent (ok : access n j xs = true) :
    j + (xs.map Prod.snd).sum = n ∧ ∀ p ∈ xs, j ≤ p.1 ∧ p.1+p.2 ≤ n := by
  induction xs generalizing j with
  | nil => simpa [access] using ok
  | cons p ps ih =>
    obtain ⟨i,w⟩ := p
    simp only [access,Bool.and_eq_true,decide_eq_true_eq] at ok
    obtain ⟨⟨rfl,limit,_⟩,ok⟩ := ok
    obtain ⟨eq,valid⟩ := ih ok
    refine ⟨by simpa [Nat.add_assoc] using eq,?_⟩
    intro p hp
    rcases List.mem_cons.mp hp with rfl|m
    · exact ⟨Nat.le_refl _,limit⟩
    have := valid p m
    exact ⟨by omega,this.2⟩

def trace (xs : List Word) (j : Nat) (result : Word) (reads : List (Nat × Nat)) :=
  decide (result = zeros (xs.drop j)) &&
    xs.all (fun x => x == 0 || x == 1) && access xs.length j reads

theorem verified (ok : trace xs j r reads = true) (test : cut < key twice (Int.ofNat j)) (s : Word) :
    Suffix twice cut (Int.ofNat j) (xs.drop j) s (s+r) ∧
    j + (reads.map Prod.snd).sum = xs.length ∧ ∀ p ∈ reads, j ≤ p.1 ∧ p.1+p.2 ≤ xs.length := by
  simp only [trace,Bool.and_eq_true,decide_eq_true_eq,List.all_eq_true,
    Bool.or_eq_true,beq_iff_eq] at ok
  rw [ok.1.1]
  exact ⟨suffix test (fun x m => ok.1.2 x (List.mem_of_mem_drop m)) _, extent ok.2⟩


open bounds scan

structure Counter where
  head : Nat
  gate : Nat
  count : Nat
  start : Nat
  hit : Nat
  sum : Nat
  array : Nat
  last : Nat
  length : Nat
  bound : Nat
  keyId : Nat
  cond : Nat
  twice : Bool

def increment (x : Nat) (v : Expr) : Bool :=
  decide (v = .sum (.input x) .one ∨ v = .sum .one (.input x))

theorem incValue (h : increment x v = true) (ρ : Env) : value ρ v = ρ x + 1 := by
  rcases of_decide_eq_true h with rfl|rfl
  · rfl
  · exact BitVec.add_comm ..

-- There must be no entry to the comparison from outside the hit path.
def unique (f : Fn) (goal prev dst : Nat) : Nat → Bool
  | 0 => false
  | n+1 =>
    sole f prev dst && (dst == goal ||
    match (find f dst).map Block.term with
    | some (.jump next _) => unique f goal dst next n
    | _ => false)

def operand (l : Counter) : Expr :=
  if l.twice then .sum (.input l.hit) (.input l.hit) else .input l.hit

def crossing (l : Counter) (f : Fn) (d : Nat) (args : List Nat) (y : Nat) (ys : List Nat) :=
  unique f l.gate l.head d f.length &&
  match reach f l.gate Expr.input d args f.length with
  | none => false
  | some mid =>
    decide (mid l.bound = .input l.bound ∧ mid l.keyId = operand l ∧
            mid l.hit = .input l.hit ∧ mid l.sum = .input l.sum) &&
    match reach f l.head (write mid l.cond (.input l.cond)) y ys f.length with
    | none => false
    | some back => increment l.hit (back l.start) && increment l.sum (back l.sum)

theorem crossed (ok : crossing l f d args y ys = true) (ρ : Env) :
    ∃ g σ b τ, ToHeader f l.gate ρ d args g σ ∧
      σ l.bound = ρ l.bound ∧ σ l.keyId = (if l.twice then ρ l.hit + ρ l.hit else ρ l.hit) ∧
      σ l.hit = ρ l.hit ∧ σ l.sum = ρ l.sum ∧
      ToHeader f l.head (upd σ l.cond (ρ l.cond)) y ys b τ ∧
      τ l.start = ρ l.hit+1 ∧ τ l.sum = ρ l.sum+1 := by
  have path := (Bool.and_eq_true_iff.mp ok).2
  split at path
  · contradiction
  rename_i terms toGate
  have ⟨eqs,after⟩ := Bool.and_eq_true_iff.mp path
  obtain ⟨bound,index,hit,sum⟩ := of_decide_eq_true eqs
  obtain ⟨g,σ,first,_,agree⟩ := reached toGate (ρ := ρ) (σ := ρ) (fun _ => rfl)
  split at after
  · contradiction
  rename_i back toHead
  have ⟨step,addOne⟩ := Bool.and_eq_true_iff.mp after
  obtain ⟨b,τ,last,_,out⟩ := reached toHead (insert agree (.input l.cond) rfl)
  refine ⟨g,σ,b,τ,first,?_,?_,?_,?_,last,?_,?_⟩
  · rw [agree,bound]; rfl
  · rw [agree,index]; unfold operand; split <;> rfl
  · rw [agree,hit]; rfl
  · rw [agree,sum]; rfl
  · rw [out,incValue step]
  · rw [out,incValue addOne]

def startOk (l : Counter) (f : Fn) : Bool :=
  match f.head? with
  | none => false
  | some b =>
    validSize ⟨l.length,some l.last⟩ b && once f ⟨l.length,some l.last⟩ &&
    decide (l.bound ∈ b.params ++ b.defs.map Prod.fst)

def counter (l : Counter) (z total : Nat) : Block :=
  ⟨l.count,[],[(z,.other 52 [l.array,l.hit,l.length]),(total,.add l.sum z)],.ret total⟩

def gateAt (l : Counter) (ps : List Nat) (y : Nat) (ys : List Nat) (n : Nat) (ns : List Nat) : Block :=
  ⟨l.gate,ps,[(l.cond,.other 0 [l.bound,l.keyId])],.branch l.cond y ys n ns⟩

def scanAt (l : Counter) (ps : List Nat) (test exit dst : Nat) (ds : List Nat) : Block :=
  ⟨l.head,ps,[(l.hit,.other 44 [l.array,l.start,l.length]),(test,.other 0 [l.last,l.hit])],
    .branch test exit [] dst ds⟩

def check (l : Counter) (f target : Fn) (test exit z total : Nat) : Bool :=
  shape f && shape target && startOk l f && f.head?.map Block.id == target.head?.map Block.id &&
  target.all (fun b => b.id == l.gate || b.id == l.count || decide (find f b.id = some b)) &&
  decide (l.count ∉ f.map Block.id ∧ z ∉ defined f ∧ total ∉ defined f ∧
    find f exit = some ⟨exit,[],[],.ret l.sum⟩ ∧ find target l.count = some (counter l z total)) &&
  match find f l.head, find f l.gate with
  | some h, some g =>
    match h.term, g.term with
    | .branch _ _ _ d ds, .branch _ y ys n ns =>
        decide (h.params.length = 2 ∧ l.start ∈ h.params ∧ l.sum ∈ h.params ∧ l.start ≠ l.sum ∧
          h = scanAt l h.params test exit d ds ∧ g = gateAt l g.params y ys n ns ∧
          find target l.gate = some (gateAt l g.params l.count [] n ns)) &&
        crossing l f d ds y ys
    | _, _ => false
  | _, _ => false

theorem checked {total : Nat} (ok : check l f target test exit z total = true) :
    find target l.count = some (counter l z total) ∧
    ∃ ps gs d ds y ys n ns,
      find f l.head = some (scanAt l ps test exit d ds) ∧
      find f l.gate = some (gateAt l gs y ys n ns) ∧
      find target l.gate = some (gateAt l gs l.count [] n ns) ∧
      crossing l f d ds y ys = true := by
  obtain ⟨header,path⟩ := Bool.and_eq_true_iff.mp ok
  refine ⟨(of_decide_eq_true (Bool.and_eq_true_iff.mp header).2).2.2.2.2,?_⟩
  split at path
  · rename_i h g head gate
    split at path
    · obtain ⟨eq,steps⟩ := Bool.and_eq_true_iff.mp path
      obtain ⟨_,_,_,_,a,b,c⟩ := of_decide_eq_true eq
      exact ⟨_,_,_,_,_,_,_,_,head.trans (congrArg some a),gate.trans (congrArg some b),c,steps⟩
    contradiction
  contradiction

end counts
