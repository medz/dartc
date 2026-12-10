/-
`placeInstances` in pub/dartc_lowering/lib/dartc_lowering.dart keeps an instance in the
frame of the activation that creates it unless the instance can outlive that activation.
A frame instance's value flows into the parameters of the blocks and callees it is passed
to; returning, storing or invoking with a value, or passing it to a callee that may keep
it, is a sink. `frame_never_sinks` proves that `accepts` admits only placements whose frame
instances flow to no sink, and `dart run tool/formal.dart` makes Lean check `accepts` on what
`placeInstances` places for generated programs.
-/
namespace placement

abbrev Value := Nat

/-- The values of a closed program's frame instances, its flows and its sinks. -/
structure Graph where
  frames : List Value
  flows : List (Value × Value)
  sinks : List Value

/-- The values that the value `a` flows to, including itself. -/
inductive Reaches (g : Graph) : Value → Value → Prop
  | refl (a : Value) : Reaches g a a
  | flow {a b c : Value} : (a, b) ∈ g.flows → Reaches g b c → Reaches g a c

/-- `held` contains the frame instances, is closed under flows and contains no sink. -/
def accepts (g : Graph) (held : List Value) : Bool :=
  g.frames.all held.contains &&
    g.flows.all (fun (a, b) => !held.contains a || held.contains b) &&
    g.sinks.all (fun s => !held.contains s)

theorem held_closed {g : Graph} {held : List Value}
    (closed : ∀ p ∈ g.flows, p.1 ∈ held → p.2 ∈ held)
    {a c : Value} (reach : Reaches g a c) (start : a ∈ held) : c ∈ held := by
  induction reach with
  | refl => exact start
  | flow step _ next => exact next (closed _ step start)

/-- What a frame instance flows to is never a sink. -/
theorem frame_never_sinks {g : Graph} {held : List Value}
    (accepted : accepts g held = true) {f v : Value}
    (frame : f ∈ g.frames) (reach : Reaches g f v) : v ∉ g.sinks := by
  simp only [accepts, Bool.and_eq_true, List.all_eq_true, List.contains_iff_mem,
    Bool.or_eq_true, Bool.not_eq_true'] at accepted
  obtain ⟨⟨frames, flows⟩, sinks⟩ := accepted
  have closed : ∀ p ∈ g.flows, p.1 ∈ held → p.2 ∈ held := by
    intro p hp start
    rcases flows p hp with outside | inside
    · exact absurd start (by simpa using outside)
    · simpa using inside
  intro sink
  have := held_closed closed reach (frames f frame)
  exact absurd this (by simpa using sinks v sink)

end placement
