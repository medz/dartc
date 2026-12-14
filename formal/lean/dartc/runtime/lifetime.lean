import Std

namespace lifetime

-- Each link stores an identity key, a conditional value and its
-- successor. The chain grows only by prepending a fresh allocation.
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

def search (xs : Chain) (key result : Nat) (loads : List Nat) :=
  decide (key ≠ 0 ∧ (xs.map Prod.fst).Nodup ∧ 0 ∉ xs.map Prod.fst ∧
    probe key 0 xs = (result,loads))

theorem search_sound (ok : search xs key result loads = true) :
    ((∃ p, (p,key) ∈ xs) → (result,key) ∈ xs) ∧
    ((¬ ∃ p, (p,key) ∈ xs) → (result,0) ∈ xs ∨
      (result = 0 ∧ ¬ ∃ p, (p,0) ∈ xs)) := by
  simp only [search, decide_eq_true_eq] at ok
  have resultEq := congrArg Prod.fst ok.2.2.2
  change (probe key 0 xs).1 = result at resultEq
  rw [← resultEq]
  exact ⟨match_found, vacancy⟩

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
  inspected : List Nat
  retained : List Gate
  cleared : List Nat
  recorded : List Nat
  dispatched : List Call

-- All of these entries are old and pending at the time of detach. The
-- closed dispatcher consumes the remaining events in any order. Tokens
-- need not be unique. The language permits a subset of these deliveries.
def detach (owner key action : Nat) (xs : List Gate) (r : Removal) : Bool :=
  decide (xs.map Prod.fst).Nodup &&
  decide (r.inspected = xs.map Prod.fst ∧
    r.retained = xs.filter (fun e => e.2.1 != key) ∧
    r.cleared = (xs.filter (fun e => e.2.1 == key)).map Prod.fst) &&
  (rewrites owner key xs).all (fun p => r.recorded.contains p) &&
  decide (r.dispatched.Perm (r.retained.map (fun e => (action, e.2.2))))

theorem detach_sound {owner key action : Nat} {xs : List Gate} {r : Removal}
    (ok : detach owner key action xs r = true) :
    r.inspected.Nodup ∧ r.inspected.length = xs.length ∧
    (∀ p ∈ rewrites owner key xs, p ∈ r.recorded) ∧
    (∀ e, e ∈ r.retained ↔ e ∈ xs ∧ e.2.1 ≠ key) ∧
    (∀ call ∈ r.dispatched, ∃ id k t, (id,k,t) ∈ xs ∧
        k ≠ key ∧ (action,t) = call) := by
  simp only [detach, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
    List.contains_iff_mem] at ok
  obtain ⟨⟨⟨unique, inspect, keep, _⟩, marked⟩, calls⟩ := ok
  refine ⟨inspect.symm ▸ unique, by simp [inspect], marked, ?_, ?_⟩
  · simp [keep]
  intro call present
  obtain ⟨⟨id,k,t⟩, mem, eq⟩ := List.mem_map.mp (calls.mem_iff.mp present)
  simp [keep] at mem
  exact ⟨id, k, t, mem.1, mem.2, eq⟩

-- Registration identity, finalizer, detachment key and external byte charge.
abbrev Claim := Nat × Nat × Nat × Nat

def removed (owner key : Nat) (c : Claim) : Bool :=
  c.2.1 == owner && c.2.2.1 == key

-- The next write goes immediately after the retained prefix. Even if
-- every item survives it cannot overwrite an item still to be read.
theorem compact_cursor (owner key : Nat) (past : List Claim) :
    (past.filter (fun c => !removed owner key c)).length ≤ past.length :=
  List.length_filter_le _ _

structure Cancellation where
  inspected : List Nat
  writes : List (Nat × Nat)
  retained : List Nat
  cleared : List Nat
  charged : Nat
  calls : List Call

def cancel (owner key : Nat) (xs : List Claim) (r : Cancellation) : Bool :=
  let kept := xs.filter (fun c => !removed owner key c)
  decide ((xs.map Prod.fst).Nodup ∧ r.inspected = xs.map Prod.fst ∧
    r.retained = kept.map Prod.fst ∧
    r.cleared = (xs.filter (removed owner key)).map Prod.fst ∧
    r.charged = (kept.map (·.2.2.2)).sum ∧ r.calls = [] ∧
    r.writes.map Prod.fst = List.range kept.length) &&
    r.writes.all (fun p => p.1 < p.2 && p.2 ≤ xs.length)

theorem cancel_sound {owner key : Nat} {xs : List Claim} {r : Cancellation}
    (ok : cancel owner key xs r = true) :
    r.inspected.Nodup ∧ r.inspected.length = xs.length ∧ r.calls = [] ∧
    (∀ p ∈ r.writes, p.1 < p.2 ∧ p.2 ≤ xs.length) ∧
    r.charged = ((xs.filter (fun c => !removed owner key c)).map (·.2.2.2)).sum ∧
    ∀ id, id ∈ r.retained ↔ ∃ o k n, (id,o,k,n) ∈ xs ∧ (o ≠ owner ∨ k ≠ key) := by
  simp only [cancel, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at ok
  obtain ⟨⟨unique, read, retained, _, charge, calls, _⟩, safe⟩ := ok
  refine ⟨read.symm ▸ unique, by simp [read], calls, safe, charge, ?_⟩
  intro id
  simp [retained, removed]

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
