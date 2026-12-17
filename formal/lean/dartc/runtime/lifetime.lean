import Std

namespace lifetime

-- The smallest object eligible for a queue bounds the number of entries.
def vector (width first last : Nat) : Bool :=
  decide (0 < width ∧ last = first + (2^33 / width) * 8)

theorem vector_sound (h : vector width first last = true)
    (fits : count * width ≤ 2^33) : first + count * 8 ≤ last := by
  obtain ⟨pos, rfl⟩ := of_decide_eq_true h
  have bound := (Nat.le_div_iff_mul_le pos).mpr fits
  omega

-- Each link stores an identity key, a conditional value and its
-- successor. Growth preserves the address of the first link.
-- Lookup consumes one link per step, including cleared properties.
abbrev Chain := List (Nat × Nat)

def probe (key empty : Nat) : Chain → Nat × List Nat
  | [] => (empty, [])
  | (p,k) :: xs =>
    if k = key then (p, [p+8])
    else
      let rest := probe key (if k = 0 then p else empty) xs
      (rest.1, (p+8) :: (p+24) :: rest.2)

theorem match_found (present : ∃ p, (p,key) ∈ xs) :
    ((probe key empty xs).1,key) ∈ xs := by
  induction xs generalizing empty with
  | nil => simp at present
  | cons cell xs ih =>
    rcases cell with ⟨p,k⟩
    by_cases same : k = key
    · simp [probe, same]
    have tail : ∃ q, (q,key) ∈ xs := by
      simpa [Ne.symm same] using present
    simp only [probe, same, ↓reduceIte]
    exact List.mem_cons_of_mem _ (ih tail)

theorem vacancy (absent : ¬ ∃ p, (p,key) ∈ xs) :
    ((probe key empty xs).1,0) ∈ xs ∨
    ((probe key empty xs).1 = empty ∧ ¬ ∃ p, (p,0) ∈ xs) := by
  induction xs generalizing empty with
  | nil => simp [probe]
  | cons cell xs ih =>
    rcases cell with ⟨p,k⟩
    have tail : ¬ ∃ q, (q,key) ∈ xs := by
      rintro ⟨q,h⟩
      exact absent ⟨q,.tail _ h⟩
    have diff : k ≠ key := by
      rintro rfl
      exact absent ⟨p,.head _⟩
    simp only [probe, diff, ↓reduceIte]
    rcases ih (empty := if k = 0 then p else empty) tail with free | ⟨result,none⟩
    · exact .inl (.tail _ free)
    rw [result]
    by_cases clear : k = 0
    · simp [clear]
    right
    simp [clear, Ne.symm clear, none]

-- The stable first cell is the owner. A full table grows behind it.
-- Each input cell gives its address, key and value before the operation.
abbrev Table := List (Nat × Nat × Nat)
def keys (xs : Table) : Chain := xs.map fun (p,k,_) => (p,k)

structure Access where
  old : Nat
  reads : List Nat
  updates : List Nat
  writes : List (Nat × Nat × Nat)
  grants : List Nat
  remembered : List Nat
  deriving DecidableEq

def readValue (xs : Table) (key : Nat) : Nat :=
  ((xs.map fun (_,k,v) => (k,v)).lookup key).getD 0

def edit (frame : Bool) (xs : Table) (key value fresh slot : Nat) (loads : List Nat) : Access :=
  let head := (xs.headD (0,0,0)).1
  let next := (xs.tail.headD (0,0,0)).1
  let old := readValue xs key
  let reads := if old = 0 then loads else loads ++ [slot+16]
  if slot = 0 ∧ value = 0 then ⟨old,reads,loads,[],[],[]⟩ else
  if slot = 0 then
    let fields := [(fresh+8,8,key), (fresh+16,8,value), (fresh+24,8,next), (head+24,8,fresh)]
    if frame then ⟨old,reads,loads ++ [head+24],fields,[],[]⟩ else
    ⟨old,reads,loads ++ [head,head+24,head+4],
      [(fresh,8,1)] ++ fields ++ [(head+4,1,0)], [32], [head]⟩
  else
    let newKey := if value = 0 then 0 else key
    let fields := [(slot+8,8,newKey), (slot+16,8,value)]
    if frame then ⟨old,reads,loads,fields,[],[]⟩ else
    ⟨old,reads,loads ++ [slot+4], fields ++ [(slot+4,1,0)], [], [slot]⟩

def access (frame : Bool) (xs : Table) (key value fresh : Nat) (trace : Access) :=
  let route := probe key 0 (keys xs)
  decide (key ≠ 0 ∧ xs ≠ [] ∧ ((keys xs).map Prod.fst).Nodup ∧
    xs.all (fun (p,k,v) => decide (0 < p ∧ p+32 ≤ fresh ∧ (k = 0 ↔ v = 0))) ∧
    trace = edit frame xs key value fresh route.1 route.2)

theorem access_sound (ok : access frame xs key value fresh trace = true) :
    ∃ slot, ((∃ p, (p,key) ∈ keys xs) → (slot,key) ∈ keys xs) ∧
      ((¬ ∃ p, (p,key) ∈ keys xs) → (slot,0) ∈ keys xs ∨
        (slot = 0 ∧ ¬ ∃ p, (p,0) ∈ keys xs)) ∧
      trace.old = readValue xs key ∧
      trace.grants = (if frame = false ∧ slot = 0 ∧ value ≠ 0 then [32] else []) ∧
      trace.remembered.length = (if frame = true ∨ slot = 0 ∧ value = 0 then 0 else 1) := by
  simp only [access, decide_eq_true_eq] at ok
  refine ⟨_, match_found (empty := 0), vacancy, ?_⟩
  rw [ok.2.2.2.2]
  by_cases z : (probe key 0 (keys xs)).1 = 0 <;>
    by_cases n : value = 0 <;> cases frame <;> simp [edit,z,n]

-- A property contributes an edge only after both its container and key
-- are reachable. Repeating the container as the key gives a strong edge.
abbrev Gate := Nat × Nat × Nat

inductive Live (roots : List Nat) (edges : List Gate) : Nat → Prop where
  | root (h : x ∈ roots) : Live roots edges x
  | edge (e : (o,k,x) ∈ edges) (owner : Live roots edges o)
      (key : Live roots edges k) : Live roots edges x

-- The witness orders the marked objects by dependency. No cycle of
-- properties without a surviving key can justify its own marks.
def justified (edges : List Gate) (seen : List Nat) : List Nat → Bool
  | [] => true
  | x :: xs =>
    (decide (x ∈ seen) || edges.any (fun (o,k,y) => decide (y = x ∧ o ∈ seen ∧ k ∈ seen))) &&
    justified edges (x :: seen) xs

theorem justified_sound {roots seen xs : List Nat} {edges : List Gate}
    (prior : ∀ x ∈ seen, Live roots edges x) (ok : justified edges seen xs = true) :
    ∀ x ∈ xs, Live roots edges x := by
  induction xs generalizing seen with
  | nil => simp
  | cons x xs ih =>
    simp only [justified, Bool.and_eq_true, Bool.or_eq_true, List.any_eq_true,
      decide_eq_true_eq] at ok
    have valid : Live roots edges x := by
      rcases ok.1 with h | ⟨⟨o,k,y⟩, e, rfl, own, key⟩
      · exact prior _ h
      · exact .edge e (prior _ own) (prior _ key)
    have more : ∀ y ∈ x :: seen, Live roots edges y := by
      intro y hy
      rcases List.mem_cons.mp hy with rfl | h
      · exact valid
      · exact prior _ h
    intro y hy
    rcases List.mem_cons.mp hy with rfl | h
    · exact valid
    · exact ih more ok.2 _ h

-- Each slot is (key, original value, value after collection). For a
-- WeakReference the key and the original value are the same.
def accepts (roots : List Nat) (edges : List Gate) (marked : List Nat)
    (slots : List Gate) : Bool :=
  justified edges roots marked &&
  roots.all (fun r => decide (r ∈ marked)) &&
  edges.all (fun (o,k,x) => decide (o ∈ marked → k ∈ marked → x ∈ marked)) &&
  slots.all (fun (k,v,after) => decide (after = if k ∈ marked then v else 0))

theorem accepts_sound {roots marked : List Nat} {edges slots : List Gate}
    (ok : accepts roots edges marked slots = true) :
    (∀ x, x ∈ marked ↔ Live roots edges x) ∧
    ∀ k v after, (k,v,after) ∈ slots →
      (Live roots edges k → after = v) ∧ (¬Live roots edges k → after = 0) := by
  simp only [accepts, Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq] at ok
  rcases ok with ⟨⟨⟨valid, seed⟩, closed⟩, weak⟩
  have exactMarks (x : Nat) : x ∈ marked ↔ Live roots edges x := by
    refine ⟨justified_sound (fun _ h => .root h) valid x, ?_⟩
    intro reach
    induction reach with
    | root h => exact seed _ h
    | edge e _ _ own key => exact closed _ e own key
  refine ⟨exactMarks, ?_⟩
  intro k v after entry
  have value := weak (k,v,after) entry
  exact ⟨fun h => by simpa [(exactMarks _).mpr h] using value,
         fun h => by simpa [mt (exactMarks _).mp h] using value⟩

-- Delivery is optional. Identity here belongs to the attachment, so
-- distinct registrations may use the same token.
def deliveries (attached : List Gate) (live offered : List Nat) : Bool :=
  decide offered.Nodup && offered.all (fun id => attached.any (fun (a,owner,target) =>
    decide (id = a ∧ owner ∈ live ∧ target ≠ 0 ∧ target ∉ live)))

theorem deliveries_sound {attached : List Gate} {live offered : List Nat}
    (ok : deliveries attached live offered = true) :
    offered.Nodup ∧ ∀ id ∈ offered, ∃ owner target, (id,owner,target) ∈ attached ∧
      owner ∈ live ∧ target ≠ 0 ∧ target ∉ live := by
  simp only [deliveries, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
    List.any_eq_true] at ok
  refine ⟨ok.1, ?_⟩
  intro id h
  rcases ok.2 id h with ⟨⟨a,owner,target⟩, entry, rfl, own, nz, gone⟩
  exact ⟨owner, target, entry, own, nz, gone⟩

abbrev Call := Nat × Nat

-- At each step the current link survives or the preceding link changes.
-- Either case consumes exactly one input entry, including adjacent matches.
def rewrites (prev key : Nat) : List Gate → List Nat
  | [] => []
  | (id,k,_) :: xs =>
    if k = key then prev :: rewrites prev key xs else rewrites id key xs

structure Removal where
  links : List Nat
  inspected : List Nat
  retained : List Gate
  cleared : List Nat
  recorded : List Nat
  dispatched : List Call

-- The managed trace starts with old, pending entries. The frame trace
-- has no collection, pending entries or dispatch. Tokens can repeat.
def detach (frame : Bool) (owner key action : Nat) (xs : List Gate) (r : Removal) : Bool :=
  decide (xs.map Prod.fst).Nodup &&
  decide (r.links = owner :: xs.map Prod.fst ∧ r.inspected = xs.map Prod.fst ∧
    r.retained = xs.filter (fun e => e.2.1 != key) ∧
    r.cleared = (if frame then [] else (xs.filter (fun e => e.2.1 == key)).map Prod.fst)) &&
  if frame then decide (r.recorded = [] ∧ r.dispatched = []) else
    (rewrites owner key xs).all (fun p => r.recorded.contains p) &&
    decide (r.dispatched.Perm (r.retained.map (fun e => (action, e.2.2))))

theorem detach_sound {owner key action : Nat} {xs : List Gate} {r : Removal}
    (ok : detach frame owner key action xs r = true) :
    r.links = owner :: r.inspected ∧
    r.cleared = (if frame then [] else (xs.filter (fun e => e.2.1 == key)).map Prod.fst) ∧
    r.inspected.Nodup ∧ r.inspected.length = xs.length ∧
    (if frame then r.recorded = [] ∧ r.dispatched = []
      else ∀ p ∈ rewrites owner key xs, p ∈ r.recorded) ∧
    (∀ e, e ∈ r.retained ↔ e ∈ xs ∧ e.2.1 ≠ key) ∧
    (∀ call ∈ r.dispatched, ∃ id k t, (id,k,t) ∈ xs ∧
        k ≠ key ∧ (action,t) = call) := by
  simp only [detach, Bool.and_eq_true, decide_eq_true_eq] at ok
  obtain ⟨⟨unique, links, inspect, keep, cleared⟩, effects⟩ := ok
  refine ⟨by rw [links, inspect], cleared, inspect.symm ▸ unique,
    by simp [inspect], ?_, by simp [keep], ?_⟩
  · cases frame <;> simp [List.all_eq_true] at effects ⊢
    · exact effects.1
    · exact effects
  intro call present
  cases frame
  case true =>
    simp at effects
    simp [effects.2] at present
  simp only [Bool.false_eq_true, ↓reduceIte, Bool.and_eq_true, decide_eq_true_eq] at effects
  have calls := effects.2
  obtain ⟨⟨id,k,t⟩, mem, eq⟩ := List.mem_map.mp (calls.mem_iff.mp present)
  simp [keep] at mem
  exact ⟨id, k, t, mem.1, mem.2, eq⟩

-- Only a collector or foreign call could observe a partially accounted
-- registration. The command publishes it and immediately records the charge.
inductive Step where
  | publish (bytes : Nat)
  | account (bytes : Nat)
  | other
  deriving DecidableEq

def charges : List Nat → List Step → Bool
  | [], [] => true
  | ns, .other :: rest => charges ns rest
  | n :: ns, .publish x :: .account y :: rest => n == x && n == y && charges ns rest
  | _, _ => false

inductive Billed : List Step → Nat → Prop where
  | empty : Billed [] 0
  | outside : Billed rest total → Billed (.other :: rest) total
  | issue : Billed rest total → Billed (.publish n :: .account n :: rest) (n + total)

theorem charges_sound (expected : List Nat) (observed : List Step)
    (ok : charges expected observed = true) : Billed observed expected.sum := by
  induction expected, observed using charges.induct with
  | case1 => exact .empty
  | case2 _ _ ih => exact .outside (ih (by simpa only [charges] using ok))
  | case3 n ns x y rest ih =>
    simp only [charges, Bool.and_eq_true, beq_iff_eq] at ok
    obtain ⟨⟨rfl, rfl⟩, more⟩ := ok
    exact .issue (ih more)
  | case4 => simp_all [charges]

-- Registration identity, finalizer, detachment key and external byte charge.
abbrev Claim := Nat × Nat × Nat × Nat

def removed (owner key : Nat) (c : Claim) : Bool :=
  c.2.1 == owner && c.2.2.1 == key

-- The next write goes immediately after the retained prefix. Even if
-- every item survives it cannot overwrite an item still to be read.
theorem compact_cursor (owner key : Nat) (past : List Claim) :
    (past.filter (fun c => !removed owner key c)).length ≤ past.length :=
  List.length_filter_le _ _

def unkeyed (x : Claim) := x.2.2.1 == 0
def front (xs : List Claim) := (xs.takeWhile unkeyed).length

-- The unkeyed entry replaces the first keyed survivor. That survivor
-- moves to the first free slot. An empty keyed part needs no exchange.
theorem exchange (left right : List Claim) (old fresh : Claim) :
    (left ++ (fresh :: right) ++ [old]).Perm (left ++ (old :: right) ++ [fresh]) := by
  have eq (x y : Claim) :
      (x :: right ++ [y]).Perm (x :: y :: right) :=
    List.Perm.cons x List.perm_append_comm
  simp only [List.append_assoc]
  exact List.Perm.append_left left ((eq fresh old).trans
    ((List.Perm.swap old fresh right).trans (eq old fresh).symm))

def moves (dest bound : Nat) : List Claim → List Nat
  | [] => []
  | x :: xs =>
    let slot := if unkeyed x then bound else dest
    dest :: slot :: moves (dest+1) (if unkeyed x then bound+1 else bound) xs

theorem moves_safe (xs : List Claim) (dest bound cursor : Nat)
    (lo : bound ≤ dest) (hi : dest ≤ cursor) :
    ∀ i ∈ moves dest bound xs, i < cursor + xs.length := by
  induction xs generalizing dest bound cursor with
  | nil => simp [moves]
  | cons x xs ih =>
    have next := ih (dest+1) (if unkeyed x then bound+1 else bound) (cursor+1)
      (by split <;> omega) (by omega)
    intro i mem
    simp only [moves, List.mem_cons] at mem
    simp only [List.length_cons]
    rcases mem with rfl | rfl | tail
    · omega
    · split <;> omega
    · have := next i tail
      omega

theorem prefix_safe (xs : List Claim) :
    front xs ≤ xs.length ∧ ∀ n ≤ front xs, ∀ c ∈ xs.take n, c.2.2.1 = 0 := by
  induction xs with
  | nil => simp [front]
  | cons c cs ih =>
    by_cases key : c.2.2.1 = 0
    · have eq : front (c :: cs) = front cs + 1 := by
        simp [front, List.takeWhile, unkeyed, key]
      rw [eq]
      refine ⟨Nat.succ_le_succ ih.1, ?_⟩
      intro n hn x hx
      cases n with
      | zero => simp at hx
      | succ n =>
        rcases List.mem_cons.mp hx with rfl | member
        · exact key
        exact ih.2 n (Nat.le_of_succ_le_succ hn) x member
    · have no : unkeyed c = false := by simp [unkeyed, key]
      have eq : front (c :: cs) = 0 := by simp [front, List.takeWhile, no]
      simp [eq]

-- New entries append to the vector. Collection can clear a surviving
-- key, but cannot turn a null key into a detachable one.
theorem append_safe (xs ys : List Claim) :
    front xs ≤ front (xs ++ ys) := by
  unfold front
  rw [List.takeWhile_append]
  split
  · rename_i h
    simp [h]
  · exact Nat.le_refl _

theorem clear_safe (xs : List Claim) (clear : Claim → Claim)
    (keep : ∀ c, unkeyed c = true → unkeyed (clear c) = true) :
    front xs ≤ front (xs.map clear) := by
  induction xs with
  | nil => simp
  | cons c cs ih =>
    cases h : unkeyed c
    · simp [front, List.takeWhile, h]
    · unfold front at *
      simp [List.takeWhile, h, keep c h, ih]

theorem skip_safe {n key : Nat} (owner : Nat) {xs : List Claim}
    (h : n ≤ front xs) (pos : key ≠ 0) :
    xs.filter (fun c => !removed owner key c) =
      xs.take n ++ (xs.drop n).filter (fun c => !removed owner key c) ∧
    xs.filter (removed owner key) = (xs.drop n).filter (removed owner key) := by
  have miss : ∀ c ∈ xs.take n, removed owner key c = false := by
    intro c mem
    simp [removed, (prefix_safe xs).2 n h c mem, Ne.symm pos]
  have left : (xs.take n).filter (fun c => !removed owner key c) = xs.take n :=
    List.filter_eq_self.mpr (fun c mem => by simp [miss c mem])
  have right : (xs.take n).filter (removed owner key) = [] :=
    List.filter_eq_nil_iff.mpr (fun c mem => by simp [miss c mem])
  constructor <;> conv => lhs; rw [← List.take_append_drop n xs, List.filter_append]
  · rw [left]
  · rw [right, List.nil_append]

-- Each possible registration uses at least 16 bytes of the 8 GiB arena.
theorem fits_count (xs : List Claim) (fits : xs.length * 16 ≤ 2^33) :
    (front xs * 8 / 8) % 2^32 = front xs := by
  have bound := (prefix_safe xs).1
  rw [Nat.mul_div_cancel _ (by decide : 0 < 8), Nat.mod_eq_of_lt (by omega)]

theorem pair_matches (owner key receiver stored : BitVec 64) :
    ((receiver ^^^ owner) ||| (stored ^^^ key)) = 0 ↔
    receiver = owner ∧ stored = key := by bv_decide

structure Cancellation where
  boundary : Nat
  inspected : List Nat
  writes : List (Nat × Nat)
  retained : List Claim
  cleared : List Nat
  charged : Nat
  calls : List Call

def cancel (owner key prior : Nat) (xs : List Claim) (r : Cancellation) : Bool :=
  let kept := xs.filter (fun c => !removed owner key c)
  decide (key ≠ 0 ∧ prior ≤ front xs ∧ r.boundary = front r.retained ∧
    r.boundary = (kept.filter unkeyed).length ∧
    (xs.map Prod.fst).Nodup ∧ r.inspected = (xs.drop prior).map Prod.fst ∧
    r.retained.Perm kept ∧
    r.cleared = (xs.filter (removed owner key)).map Prod.fst ∧
    r.charged = (kept.map (·.2.2.2)).sum ∧ r.calls = [] ∧
    r.writes.map Prod.fst = moves prior prior (kept.drop prior)) &&
    r.writes.all (fun p => p.1 < p.2 && p.2 ≤ xs.length)

theorem cancel_sound {owner key prior : Nat} {xs : List Claim} {r : Cancellation}
    (ok : cancel owner key prior xs r = true) :
    r.inspected.Nodup ∧ r.inspected.length + prior = xs.length ∧ r.calls = [] ∧
    r.boundary = front r.retained ∧ r.retained.Perm (xs.filter (fun c => !removed owner key c)) ∧
    r.cleared = ((xs.drop prior).filter (removed owner key)).map Prod.fst ∧
    (∀ p ∈ r.writes, p.1 < p.2 ∧ p.2 ≤ xs.length) ∧
    r.charged = ((xs.filter (fun c => !removed owner key c)).map (·.2.2.2)).sum ∧
    ∀ id, id ∈ r.retained.map Prod.fst ↔ ∃ o k n, (id,o,k,n) ∈ xs ∧ (o ≠ owner ∨ k ≠ key) := by
  simp only [cancel, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at ok
  obtain ⟨⟨pos, bound, after, _, unique, read, retained, cleared, charge, calls, _⟩, safe⟩ := ok
  refine ⟨?_, ?_, calls, after, retained, ?_, safe, charge, ?_⟩
  · rw [read]
    exact unique.sublist ((List.drop_sublist prior xs).map Prod.fst)
  · simp [read, Nat.sub_add_cancel (Nat.le_trans bound (prefix_safe xs).1)]
  · rw [cleared, (skip_safe owner bound pos).2]
  intro id
  rw [(retained.map Prod.fst).mem_iff]
  simp [removed]

structure Resource where
  target : Nat
  attached : Bool
  call : Call
  bytes : Nat

structure Report where
  collected : List Call
  shutdown : List Call
  again : List Call
  guarded : Bool
  remaining : Nat
  closed : Nat

-- Once a particular collection has made its decision, each active
-- obligation belongs either to that collection or to shutdown.
def releases (resources : List Resource) (live : List Nat) (r : Report) : Bool :=
  let active := resources.filter (·.attached)
  let due := fun x : Resource => decide (x.target ∉ live)
  let kept := active.filter (fun x => !due x)
  r.guarded && decide (r.collected.Perm ((active.filter due).map (·.call)) ∧
    r.shutdown.Perm (kept.map (·.call)) ∧ r.again = [] ∧
    r.remaining = (kept.map (·.bytes)).sum ∧ r.closed = 0)

theorem releases_sound {resources : List Resource} {live : List Nat} {r : Report}
    (ok : releases resources live r = true) :
    r.guarded = true ∧ r.closed = 0 ∧ r.again = [] ∧
    ∀ token, (r.collected ++ r.shutdown).count token =
      ((resources.filter (·.attached)).map (·.call)).count token := by
  simp only [releases, Bool.and_eq_true, decide_eq_true_eq] at ok
  rcases ok with ⟨guarded, now, later, again, _, closed⟩
  refine ⟨guarded, closed, again, ?_⟩
  have all := (List.filter_append_perm (fun x : Resource => decide (x.target ∉ live))
      (resources.filter (·.attached))).map (·.call)
  rw [List.map_append] at all
  exact ((now.append later).trans all).count_eq

end lifetime
