import dartc.runtime.lines
import dartc.optimize.blocks

namespace batches
open mir

-- The caller's signed progression is observed before the back edge.
structure Loop where
  start : Nat
  stop : Nat
  stride : Nat
  count : Nat

def fits (p : Loop) :=
  decide (0 < p.stride ∧ 1 < p.count ∧ p.start + (p.count - 1) * p.stride < p.stop ∧
    p.stop ≤ p.start + p.count * p.stride ∧ p.start + p.count * p.stride < 2^63)

theorem visits (ok : fits p = true) {i : Nat} (hi : i ≤ p.count) :
    (p.start + i * p.stride < p.stop ↔ i < p.count) ∧
    p.start + i * p.stride < 2^63 := by
  simp only [fits, decide_eq_true_eq] at ok
  have last := Nat.mul_le_mul_right p.stride hi
  refine ⟨⟨fun h => ?_, fun h => ?_⟩, by omega⟩
  · apply Nat.lt_of_le_of_ne hi
    intro eq
    rw [eq] at h
    omega
  · have q := Nat.mul_le_mul_right p.stride (show i ≤ p.count - 1 by omega)
    omega

-- The shape of the independent user caller. Its only call passes
-- the original argument, so neither the counter nor a previous result
-- can reach the next invocation.
def owner (p : Loop) : Fn :=
  [⟨0, [0], [(1,.lit (BitVec.ofNat 64 p.start))], .jump 1 [1]⟩,
   ⟨1, [2], [(3,.lit (BitVec.ofNat 64 p.stop)), (4,.other 0 [2,3])], .branch 4 2 [] 3 []⟩,
   ⟨2, [], [(5,.call [0]), (6,.lit (BitVec.ofNat 64 p.stride)), (7,.add 2 6)], .jump 1 [7]⟩,
   ⟨3, [], [(8,.other 1 [])], .ret 8⟩]

def schedule (f : Fn) (p : Loop) (args : List Nat) :=
  fits p && decide (p.stop < 2^63 ∧ f = owner p ∧ args = [0])

theorem counted (ok : schedule f p args = true) {i : Nat} (hi : i ≤ p.count) :
    f = owner p ∧ args = [0] ∧
    (p.start + i * p.stride < p.stop ↔ i < p.count) ∧
    p.start + i * p.stride < 2^63 := by
  simp only [schedule, Bool.and_eq_true, decide_eq_true_eq] at ok
  exact ⟨ok.2.2.1, ok.2.2.2, visits ok.1 hi⟩

-- 10 * 3435973837 = 2^35 + 2. The discarded fraction cannot round up.
theorem divide (n : Nat) (h : n < 2^32) :
    n * 3435973837 < 2^64 ∧ (n * 3435973837) / 2^35 = n / 10 ∧
    n - 10 * (n / 10) = n % 10 ∧ (0 < n → n / 10 < n) := by
  omega

-- Bytes in the filled suffix are preserved by the call and the write.
-- Each reverse append either consumes fresh space or reuses the very
-- same line at the corresponding offset in the preceding full suffix.
theorem room (left width : Nat) (h : 11 ≤ left) (w : 0 < width ∧ width ≤ 11) :
    left - width + width = left ∧ left - width < left := by omega

def copies (n : Nat) (line : List Nat) := (List.replicate n line).flatten

theorem reuse (line : List Nat) (n : Nat) :
    copies (n+1) line = line ++ copies n line := by
  simp [copies, List.replicate_succ]

theorem suffix (line : List Nat) (n k : Nat) :
    (copies (k+n) line).drop (k*line.length) = copies n line := by
  induction k with
  | zero => simp
  | succ k ih =>
    rw [Nat.succ_add, reuse, Nat.succ_mul, Nat.add_comm, ← List.drop_drop]
    simp [ih]

-- In the source, operation 2 passes the printed integer to a private
-- projection. A retained block may not contain such an effect.
def silent (d : lines.Def) : Bool :=
  match d.2 with
  | .other 2 _ => false
  | _ => true

def replaced (b c : Block) : Bool :=
  match c.term, b.term, b.defs.drop c.defs.length with
  | .ret x, .ret r, [(v, .other 2 [y]), (w, .other 1 [])] =>
    decide (x = y ∧ r = w ∧ b.defs = c.defs ++ [(v, .other 2 [x]), (r, .other 1 [])])
  | _, _, _ => false

def producer (f g : Fn) : Bool :=
  lines.forward f && lines.forward g && decide ((defined f).Nodup ∧ (defined g).Nodup ∧
    f.map (·.id) = g.map (·.id) ∧ (g.map (·.id)).Nodup) && f.all fun b =>
    g.any fun c => decide (b.id = c.id ∧ b.params = c.params) &&
      c.defs.all silent && (decide (b = c) || replaced b c)

theorem projected (h : producer f g = true) (hb : b ∈ f) :
    ∃ c ∈ g, b.id = c.id ∧ b.params = c.params ∧ c.defs.all silent = true ∧
    (b = c ∨ ∃ x v r, c.term = .ret x ∧ b.term = .ret r ∧
      b.defs = c.defs ++ [(v, .other 2 [x]), (r, .other 1 [])]) := by
  simp only [producer, Bool.and_eq_true, List.all_eq_true, List.any_eq_true,
    decide_eq_true_eq, Bool.or_eq_true] at h
  obtain ⟨c, hc, hc', ht⟩ := h.2 b hb
  refine ⟨c, hc, hc'.1.1, hc'.1.2, List.all_eq_true.mpr hc'.2, ?_⟩
  rcases ht with rfl | changed
  · exact .inl rfl
  right
  unfold replaced at changed
  split at changed
  · rename_i x r v y w h1 h2 _
    simp only [decide_eq_true_eq] at changed
    exact ⟨x, v, r, h1, h2, changed.2.2⟩
  · contradiction

-- Count the real calls between writes. Partial writes and interrupted
-- requests stay in the same group until a new call is observed.
structure Flush where
  calls : Nat
  requests : List lines.Request

def valid (line : List Nat) (terminal : Bool) (f : Flush) :=
  decide (0 < f.calls ∧ (terminal = true → f.calls = 1) ∧
    f.calls * line.length ≤ 3968) && lines.complete (copies f.calls line) f.requests

def total (fs : List Flush) := (fs.map (·.calls)).sum

def bytes (fs : List Flush) := fs.flatMap fun f => f.requests.flatMap lines.sent

theorem combine (line : List Nat) (m n : Nat) :
    copies (m+n) line = copies m line ++ copies n line := by
  induction m with
  | zero => simp [copies]
  | succ m ih => rw [Nat.succ_add, reuse, reuse line m, ih, List.append_assoc]

theorem emitted (ok : fs.all (valid line terminal) = true) :
    bytes fs = copies (total fs) line := by
  induction fs with
  | nil => simp [bytes, total, copies]
  | cons f fs ih =>
    simp only [List.all_cons, Bool.and_eq_true] at ok
    have sent := lines.written (Bool.and_eq_true_iff.mp ok.1).2
    change f.requests.flatMap lines.sent ++ bytes fs = _
    rw [sent, ih ok.2]
    simp only [total, List.map_cons, List.sum_cons, combine]

def check (x : Word) (count : Nat) (terminal : Bool)
    (digits : List Nat) (fs : List Flush) (status : Nat) :=
  interpolation.decimal digits x && decide (status = 0 ∧ total fs = count) &&
    fs.all (valid (digits ++ [10]) terminal)

theorem ordered (ok : check x count terminal digits fs status = true) :
    command.parse digits = some x ∧ status = 0 ∧ total fs = count ∧
    bytes fs = copies count (digits ++ [10]) := by
  simp only [check, Bool.and_eq_true, decide_eq_true_eq] at ok
  have d := ok.1.1
  simp only [interpolation.decimal, Bool.and_eq_true, beq_iff_eq] at d
  exact ⟨d.2, ok.1.2.1, ok.1.2.2, by rw [emitted ok.2, ok.1.2.2]⟩

end batches
