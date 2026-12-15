import dartc.optimize.mir

namespace byteStorage
open mir

-- After construction the base may occur only in receiver position.
-- Length comes from the original count, never from a dynamic dispatch.
def indexed (x : Nat) : Op → Bool
  | .other 1 [a, i] => a == x && i != x
  | .other 2 [a, i, v] => a == x && i != x && v != x
  | _ => false

def privateBase (f : Fn) (x tag : Nat) : Bool :=
  (f.any fun b => b.defs.any fun (v, o) =>
    v == x && match o with
    | .other k [_] => k == tag + 3
    | _ => false) &&
  f.all fun b => !b.term.inputs.contains x && b.defs.all fun d =>
    !d.2.inputs.contains x || indexed x d.2

theorem no_transfer (h : privateBase f x tag = true) (hb : b ∈ f) :
    x ∉ b.term.inputs := by
  have a := List.all_eq_true.mp (Bool.and_eq_true_iff.mp h).2 b hb
  simpa using (Bool.and_eq_true_iff.mp a).1

theorem only_indexed (h : privateBase f x tag = true) (hb : b ∈ f)
    (hd : (v, o) ∈ b.defs) (use : x ∈ o.inputs) : indexed x o = true := by
  have a := List.all_eq_true.mp (Bool.and_eq_true_iff.mp h).2 b hb
  have u := List.all_eq_true.mp (Bool.and_eq_true_iff.mp a).2 _ hd
  simpa [use] using u

end byteStorage
