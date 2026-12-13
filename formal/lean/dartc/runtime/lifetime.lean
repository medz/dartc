import Std

namespace lifetime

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
