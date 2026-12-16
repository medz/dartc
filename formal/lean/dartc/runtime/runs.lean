import dartc.runtime.spans
import dartc.isa.allocation

namespace runs
open collection spans

-- One word covers 2048 bytes. In the compact layout covering one
-- eight-line group at a time may retain neighbours, never a live hole.
def meets (live : List Span) (lo hi : Nat) : Bool :=
  live.any fun s => decide (s.1 < hi ∧ lo < s.2)

def line (compact : Bool) (word i : Nat) : Span :=
  let n := if compact then i / 8 * 8 else i
  let origin := word * 2048 + n * 32
  (origin, origin + if compact then 256 else 32)

def stamp (compact : Bool) (live : List Span) (word data : Nat) : Bool :=
  (List.range 64).all fun i =>
    let s := line compact word i
    data.testBit (63 - i) == meets live s.1 s.2

theorem stamp_sound (h : stamp compact live word data = true)
    {i x : Nat} (bit : i < 64) (addr : x / 32 = word * 64 + i)
    (inUse : Covers live x) : data.testBit (63 - i) = true := by
  have eq := List.all_eq_true.mp h i (List.mem_range.mpr bit)
  simp only [beq_iff_eq] at eq
  rw [eq]
  obtain ⟨s, mem, lo, hi⟩ := inUse
  refine List.any_eq_true.mpr ⟨s, mem, decide_eq_true ?_⟩
  cases compact <;> simp only [line, Bool.false_eq_true, ↓reduceIte] <;> omega

-- The first occupied granule ends the reusable prefix at the largest
-- aligned boundary that does not include bytes of the live header.
def beforeHeader (header start limit : Nat) : Bool :=
  decide (start = 0 ∧ limit = header / 32 * 32)

theorem beforeHeader_sound {header start limit : Nat} (h : beforeHeader header start limit = true) :
    limit ≤ header ∧ header < limit + 32 ∧
    ∀ n, n % 32 = 0 → n ≤ header → n ≤ limit := by
  obtain ⟨_, rfl⟩ := of_decide_eq_true h
  refine ⟨by omega, by omega, ?_⟩
  intro n aligned fits
  omega

-- With at least 32 KiB live, two equal observations always reach the
-- ceiling, even starting from the first 64 KiB grant.
def headroom (live : Nat) := min 8388608 (max 524288 (16 * live)) + live / 8

def allowance (prior live budget : Nat) : Bool :=
  decide (65536 ≤ prior ∧ prior ≤ 8388608 + 2^33 / 8 ∧ live ≤ 2^33 ∧
    budget = min (headroom live) (prior + 8 * live))

theorem allowance_sound (h : allowance prior live budget = true) :
    65536 ≤ budget ∧ budget ≤ 8388608 + live / 8 ∧
    min prior (524288 + live / 8) ≤ budget ∧ 16 * live < 2^63 ∧
    budget ≤ prior + 8 * live ∧ prior + 8 * live < 2^63 ∧
    live + budget < 2^63 ∧
    (32768 ≤ live → min (headroom live) (budget + 8 * live) = headroom live) := by
  obtain ⟨_, _, _, rfl⟩ := of_decide_eq_true h
  unfold headroom
  omega

-- A grant reduces the distance to a full trace even when the marked
-- set does not grow. The full trace resets the distance from survivors.
def pressure (prior old spent live young next : Nat) : Bool :=
  decide (young = (if old + spent / 8 < prior then 1 else 0) ∧
    next = if young = 1 then prior - spent / 8 else live * 2)

theorem pressure_sound (h : pressure prior old spent live young next = true) :
    (young = 1 ↔ spent < 8 * (prior - old)) ∧
    (young = 1 → old < next ∧ (8 ≤ spent → next < prior)) ∧
    (young ≠ 1 → young = 0 ∧ next = 2 * live) := by
  obtain ⟨rfl, rfl⟩ := of_decide_eq_true h
  split <;> simp <;> omega

-- A live prefix and the next header (or the sentinel) determine the
-- first free run. Its endpoint is the first occupied bit after the gap.
def scanned (low stop : Nat) (grant : Span) (reads : List Nat) : Bool :=
  decide (low < stop ∧ grant = (low, stop) ∧
    reads = List.range (stop / 2048 + 1))

theorem scanned_sound (h : scanned low stop grant reads = true) :
    grant = (low, stop) ∧ reads.Nodup ∧
    (∀ i, i ∈ reads ↔ 2048 * i ≤ stop) ∧
    (∀ k, grant.1 ≤ k → k < grant.2 → k / 2048 ∈ reads) := by
  obtain ⟨_, rfl, rfl⟩ := of_decide_eq_true h
  refine ⟨rfl, List.nodup_range, ?_, ?_⟩
  · intro i
    rw [List.mem_range]
    omega
  · simp only [List.mem_range]
    omega

-- The starting position and the leading occupied bits fit in one
-- word whenever the shifted complement is nonzero.
theorem continuation (w : BitVec 64) (skip : Nat)
    (hit : (~~~w <<< skip) ≠ 0#64) :
    let count := (~~~w <<< skip).clz.toNat
    skip + count < 64 ∧ w.getLsbD (63 - (skip + count)) = false ∧
      w <<< ((skip + count) % 64) = (w <<< skip) <<< count := by
  have lt := BitVec.clz_lt_iff_ne_zero.mpr hit
  rw [BitVec.lt_def] at lt
  change (~~~w <<< skip).clz.toNat < 64 at lt
  have bit := BitVec.getLsbD_true_clz_of_ne_zero (by decide) hit
  simp at bit
  dsimp only
  have pos : skip + (~~~w <<< skip).clz.toNat < 64 := by omega
  refine ⟨pos, ?_, ?_⟩
  · rw [Nat.add_comm, ← Nat.sub_sub]
    exact bit.2.2
  · rw [Nat.mod_eq_of_lt pos, BitVec.shiftLeft_add]

-- Rounding up the left endpoint and down the right endpoint identifies
-- exactly those runs containing a whole empty word.
def wide (s : Span) : Bool := decide ((s.1 + 2047) / 2048 < s.2 / 2048)

theorem no_omission (s : Span) (fits : 4096 ≤ s.2 - s.1) : wide s = true := by
  simp only [wide, decide_eq_true_eq]
  omega

-- The longest line-aligned gap without a whole word spans two
-- partial words. A request larger than it can leave it for later.
theorem partial_bound (s : Span) (lo : s.1 % 32 = 0) (hi : s.2 % 32 = 0)
    (short : wide s = false) : s.2 - s.1 ≤ 4032 := by
  simp only [wide, decide_eq_false_iff_not] at short
  omega

def straddle (cap left right headGrant tail stop upper first fine high later : Nat) (same : Bool) : Bool :=
  same && decide (left = 64 ∧ right = 6112 ∧ headGrant = 0 ∧
    tail = cap ∧ right ≤ cap ∧ cap + 4032 < stop ∧ upper + 2^20 = 2^33 ∧
    stop ≤ upper ∧ first = upper ∧ fine ≤ left ∧ high = first + 4096 ∧
    later = 2080 ∧ later + 4032 = right)

theorem straddle_sound
    (h : straddle cap left right headGrant tail stop upper first fine high later same = true) :
    same = true ∧ wide (later, right) = false ∧ later + 4032 ≤ first ∧
    fine < later ∧ stop ≤ first := by
  simp only [straddle, Bool.and_eq_true, decide_eq_true_eq] at h
  simp only [wide, decide_eq_false_iff_not]
  exact ⟨h.1, by omega, by omega, by omega, by omega⟩

-- With the high bit first, a head is a free line with a busy predecessor,
-- or the first free line at the left boundary of a word. Ignore the
-- endpoints when looking for two neighbours in the same word.
def heads (w : BitVec 64) := ~~~w &&& ((w >>> 1) ||| 0x8000000000000000#64)

def starts (w : BitVec 64) :=
  -1#64 - (w ||| ((w <<< 2) >>> 1))

def singles (w : BitVec 64) :=
  -1#64 - (w ||| ((-1#64 - (w >>> 1)) ||| (-1#64 - (w <<< 1))))

theorem splitHeads (w : BitVec 64) :
    ((heads w &&& starts w) ||| singles w) = heads w ∧
    starts w &&& singles w = 0 ∧
    singles w = ~~~w &&& (w >>> 1) &&& (w <<< 1) ∧
    singles w &&& 0x8000000000000001#64 = 0 := by
  unfold heads starts singles
  bv_decide

-- The start cursor and the address of the actual bitmap load give
-- the shift. The mask is the operand passed to the leading-zero count.
def single (live : List Span) (prior row word mask result next : Nat) : Bool :=
  let shift := prior - row * 64
  let bits := singles (BitVec.ofNat 64 word) <<< shift
  let index := row * 64 + shift + bits.clz.toNat
  stamp false live row word && decide (shift < 64 ∧ bits ≠ 0#64 ∧
    mask = bits.toNat ∧ result = index * 32 ∧ next = index + 1)

theorem single_sound (h : single live prior row word observed result next = true) :
    prior < next ∧ next ≤ (row + 1) * 64 ∧ result + 32 = next * 32 ∧
    (singles (BitVec.ofNat 64 word) &&& starts (BitVec.ofNat 64 word)) = 0 := by
  simp only [single, Bool.and_eq_true, decide_eq_true_eq] at h
  obtain ⟨_, _, hit, _, ptr, after⟩ := h
  have lt := BitVec.clz_lt_iff_ne_zero.mpr hit
  rw [BitVec.lt_def] at lt
  change (singles (BitVec.ofNat 64 word) <<< (prior - row * 64)).clz.toNat < 64 at lt
  have pos := BitVec.getLsbD_true_clz_of_ne_zero (by decide) hit
  simp at pos
  rw [BitVec.and_comm, (splitHeads _).2.1]
  refine ⟨by omega, ?_, by omega, rfl⟩
  omega

-- A failed search consumes the rest of this word. A hit consumes
-- everything up to and including the selected bit.
theorem lineProgress (i limit zeros : Nat)
    (room : i < limit) (word : limit % 64 = 0) (hit : i % 64 + zeros < 64) :
    i < (i/64 + 1)*64 ∧ (i/64 + 1)*64 ≤ limit ∧
    i < i + zeros + 1 ∧ i + zeros + 1 ≤ limit := by omega

def ordinary : List Span → List Span
  | [] => []
  | s :: rest => s :: (rest.filter wide ++ rest.filter (fun r => !wide r))

def immediate (s : Span) : Bool :=
  decide (s.1 + 32 ≠ s.2 ∨ s.1 % 2048 = 0 ∨ s.2 % 2048 = 0)

def sweep (xs : List Span) :=
  ordinary (xs.filter immediate) ++ xs.filter (fun s => !immediate s)

theorem ordinary_perm (xs : List Span) : (ordinary xs).Perm xs := by
  cases xs with
  | nil => exact .nil
  | cons x xs =>
    exact .cons x (List.filter_append_perm wide xs)

theorem permutation (xs : List Span) : (sweep xs).Perm xs :=
  ((ordinary_perm _).append_right _).trans (List.filter_append_perm immediate xs)

def partition (live free got : List Span) (epoch : Bool) : Bool :=
  epoch && decide ((live ++ free).Pairwise Apart ∧
    free.Pairwise (fun a b => a.1 < b.1) ∧ got = sweep free)

theorem partition_sound (h : partition live free got epoch = true) :
    epoch = true ∧ (live ++ got).Pairwise Apart ∧
    ∀ b, Covers free b ↔ Covers got b := by
  simp only [partition, Bool.and_eq_true, decide_eq_true_eq] at h
  obtain ⟨eq, init, _, rfl⟩ := h
  have p := permutation free
  have symm : ∀ {a b : Span}, Apart a b → Apart b a := fun h => Or.symm h
  refine ⟨eq, ((p.append_left live).pairwise_iff symm).mpr init, ?_⟩
  intro b
  simp only [Covers, p.mem_iff]

def isolated (live free : List Span) (same : Bool) (got : List Span) (cursors : List Nat) :=
  partition live free got same && decide (
    cursors = got.map (fun r => if immediate r then 0 else r.2 / 32))

theorem isolated_sound (h : isolated live free same got cursors = true) :
    same = true ∧ (live ++ got).Pairwise Apart ∧
    (∀ b, Covers free b ↔ Covers got b) ∧
    ∀ r ∈ got, immediate r = false → r.2 / 32 ∈ cursors := by
  obtain ⟨p, steps⟩ := Bool.and_eq_true_iff.mp h
  obtain ⟨eq, apart, cover⟩ := partition_sound p
  refine ⟨eq, apart, cover, ?_⟩
  intro r mem deferred
  rw [of_decide_eq_true steps]
  exact List.mem_map.mpr ⟨r, mem, by simp [deferred]⟩

-- The three sweep cursors cannot move backwards during a collection.
-- Changing from word to line search or to the upper part of the arena
-- consumes the last position in the corresponding interval.
def advances (last : Nat) (a b : Nat × Nat × Nat) : Bool :=
  decide (a.1 ≤ b.1 ∧ a.2.1 ≤ b.2.1 ∧ a.2.2 ≤ b.2.2 ∧
    b.1 ≤ last ∧ b.2.1 ≤ last ∧ b.2.2 ≤ last ∧ a ≠ b)

def remaining (last : Nat) (p : Nat × Nat × Nat) :=
  last - p.1 + (last - p.2.1) + (last - p.2.2)

theorem progress (h : advances last a b = true) :
    remaining last b < remaining last a := by
  obtain ⟨h1, h2, h3, l1, l2, l3, ne⟩ := of_decide_eq_true h
  simp only [remaining]
  have d : a.1 ≠ b.1 ∨ a.2.1 ≠ b.2.1 ∨ a.2.2 ≠ b.2.2 := by
    by_cases x : a.1 = b.1
    · by_cases y : a.2.1 = b.2.1
      · exact Or.inr (Or.inr fun z => ne (Prod.ext x (Prod.ext y z)))
      · exact Or.inr (Or.inl y)
    · exact Or.inl x
  omega

-- Each slot holds one width. A group starts on a whole number of
-- strides. A general allocation can take its remainder all at once.
def slot (width tag : Nat) : Nat :=
  184 + 16 * ((width - 16) / 8 * 64 + tag % 64)

theorem oneWidth {a b u v : Nat} (same : slot a u = slot b v)
    (lo : 16 ≤ a) (aligned : a % 8 = 0)
    (lo' : 16 ≤ b) (aligned' : b % 8 = 0) : a = b := by
  unfold slot at same
  omega

theorem consume {w p stop : Nat} (room : ∃ k, stop = p + k * w) :
    (p + w ≤ stop → ∃ k, stop = p + w + k * w) ∧
    (stop < p + w → p = stop) := by
  obtain ⟨_|k, rfl⟩ := room
  · simp only [Nat.zero_mul, Nat.add_zero]
    exact ⟨fun le => ⟨0, by simp [show w = 0 by omega]⟩, fun _ => True.intro⟩
  · rw [Nat.succ_mul]
    exact ⟨fun _ => ⟨k, by omega⟩, by omega⟩

def group (cap width tag cut first second : Nat) (arm : Bool) (code reads : List Nat) : Bool :=
  let p := slot width tag
  decide (16 ≤ width ∧ width % 8 = 0 ∧ width ≤ 64 ∧
    allocation.groupMask arm (slot width 0) code = some 63 ∧
    reads = [p, p+8, 24, 16, p, p+8] ∧
    cap = cut + 4096 / width * width ∧ first = cut ∧ second = first + width)

theorem group_sound (h : group cap width tag cut first second arm code reads = true) :
    (∀ t : BitVec 64, (allocation.groupMask arm (slot width 0) code).map
      (fun bits => (t &&& bits).toNat) = some (t.toNat % 64)) ∧
    slot width tag + 16 ≤ 184 + 7 * 64 * 16 ∧
    reads.head? = some (slot width tag) ∧
    ∃ k, cap = second + width + k * width := by
  simp only [group, decide_eq_true_eq] at h
  obtain ⟨lo, aligned, hi, decoded, rfl, rfl, rfl, rfl⟩ := h
  refine ⟨?_, by unfold slot; omega, rfl, ?_⟩
  · intro t
    rw [decoded, Option.map_some, BitVec.toNat_and]
    exact congrArg some (Nat.and_two_pow_sub_one_eq_mod t.toNat 6)
  have ge : 2 ≤ 4096 / width := (Nat.le_div_iff_mul_le (by omega)).mpr (by omega)
  refine ⟨4096 / width - 2, ?_⟩
  have split := congrArg (· * width) (Nat.sub_add_cancel ge)
  rw [Nat.add_mul] at split
  omega

-- One grant is split from the high end for a sequence of equal-width
-- instances. Any unconsumed suffix must still be available to a general
-- allocation. Charging the transfer twice would shorten the next cycle.
def transfer (cap width cut first second front rest stop debit : Nat)
    (same : Bool) : Bool :=
  same && decide (0 < width ∧ 0 < cut ∧ first = cut ∧ front = 0 ∧
    second = first + width ∧ rest = second + width ∧ rest < cap ∧
    stop = cap ∧ debit = cap)

theorem transfer_sound
    (ok : transfer cap width cut first second front rest stop debit same = true) :
    same = true ∧ debit = cap ∧
    let parts := [(front,cut),(first,first+width),(second,second+width),(rest,stop)]
    parts.Pairwise Apart ∧ ∀ b, Covers parts b ↔ b < cap := by
  simp only [transfer, Bool.and_eq_true, decide_eq_true_eq] at ok
  obtain ⟨eq, positive, nonempty, rfl, rfl, rfl, rfl, bound, rfl, rfl⟩ := ok
  refine ⟨eq, rfl, ?_⟩
  constructor
  · simp [Apart] <;> omega
  · intro b
    simp only [Covers, List.mem_cons, List.not_mem_nil, or_false, or_and_right,
      exists_or, exists_eq_left]
    omega

-- Use the full index for arrays that can survive ordinary allocation.
-- The sole writable zero-fill section in these programs is heap state.
def indexedBytes : Nat :=
  let bins := 4096 / 8 + (33 - 12 + 1)
  184 + 7 * 64 * 16 + 8 * ((bins + 63) / 64 + bins)

def stateBytes (always empty : Bool) :=
  if always then 96 else if empty then 48 else indexedBytes

def storage (always empty : Bool) (lower first count limit state layouts maps : Nat) : Bool :=
  decide (count = stateBytes always empty ∧
    count = state ∧ (layouts = 0 ↔ always = false ∧ empty = true) ∧
    (maps = 0 ↔ empty = true) ∧ lower ≤ first ∧ first + count ≤ limit)

theorem storage_sound (ok : storage always empty lower first count limit state layouts maps = true)
    (i : Nat) (touched : i < stateBytes always empty) :
    lower ≤ first + i ∧ first + i < first + count ∧ first + i < limit := by
  obtain ⟨size, _, _, _, lo, hi⟩ := of_decide_eq_true ok
  omega

theorem metadata_sound (ok : storage always empty lower first count limit state layouts maps = true)
    (live : empty = false) : count = state ∧ 0 < layouts ∧ 0 < maps := by
  obtain ⟨_, bound, desc, stack, _⟩ := of_decide_eq_true ok
  simp [live] at desc stack
  exact ⟨bound, Nat.pos_of_ne_zero desc, Nat.pos_of_ne_zero stack⟩

-- Both clear ranges follow the occupied intervals. They stay below
-- the work stack, leaving the unreached middle of the bitmap alone.
def clears (state length base origin low high : Nat) (writes : List (Nat × Nat × Nat)) : Bool :=
  decide (length = indexedBytes ∧
    state + length ≤ base ∧ origin = base + 2^33 + 2^16 + 2^25 ∧
    low ≤ high ∧ high ≤ 2^33 ∧ low % 2048 = 0 ∧ high % 2048 = 0 ∧
    writes = [(origin - low / 256, 0, low / 256),
              (origin - 2^25, 0, (2^33 - high) / 256),
              (state + 184, 0, length - 184)])

theorem clears_sound {state length base origin low high writes}
    (h : clears state length base origin low high writes = true) :
    writes.map (fun w => (w.1, w.1 + w.2.2)) =
      [(origin - low / 256, origin),
       (origin - 2^25, origin - high / 256),
       (state + 184, state + length)] ∧
    ∀ w ∈ writes, w.2.1 = 0 ∧ (w.1 + w.2.2 ≤ base ∨ base + 2^33 ≤ w.1) ∧
      (w.1 + w.2.2 ≤ origin - high / 256 ∨
      (origin - low / 256 ≤ w.1 ∧ w.1 + w.2.2 ≤ origin)) := by
  obtain ⟨size, separate, mark, ordered, bound, lo, hi, rfl⟩ := of_decide_eq_true h
  rw [show indexedBytes = 11696 by decide] at size
  constructor
  · simp <;> omega
  · intro w member
    simp only [List.mem_cons, List.not_mem_nil, or_false] at member
    rcases member with rfl|rfl|rfl <;> simp <;> omega

-- The single reservation grows from both ends. No address in the
-- intervening unused interval is a root, even on a word boundary.
def member (low high address : Nat) : Bool :=
  let i := address / 32
  let bound := if i < high / 32 then low / 32 else 2^28
  decide (i < bound ∧ address % 8 = 0)

theorem member_sound (lo : low % 32 = 0) (hi : high % 32 = 0)
    (bound : low ≤ 2^33) :
    member low high a = true ↔
      (a < low ∨ high ≤ a) ∧ a < 2^33 ∧ a % 8 = 0 := by
  simp only [member, decide_eq_true_eq]
  split <;> omega

def arena (low high bytes base : Nat) (observed : List (Nat × Bool)) : Bool :=
  decide (low ≤ high ∧ base = high ∧ low % 2048 = 0 ∧ high % 2048 = 0 ∧
    base + bytes ≤ 2^33 ∧ 2^33 < base + bytes + 2048) &&
    observed.all fun (a,inside) => inside == member low high a

theorem arena_sound (h : arena low high bytes base observed = true) :
    Apart (0,low) (base,base+bytes) ∧ base + bytes ≤ 2^33 ∧
    ∀ a b, (a,b) ∈ observed → (low ≤ a → a < high → b = false) ∧
      (base ≤ a → a < base + bytes → a % 8 = 0 → b = true) := by
  simp only [arena, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
    Prod.forall, beq_iff_eq] at h
  obtain ⟨⟨sep, rfl, _, _, bound, _⟩, seen⟩ := h
  refine ⟨Or.inl sep, bound, ?_⟩
  intro a b mem
  rw [seen a b mem]
  have h := member_sound (a := a) (low := low) (high := base)
    (by omega) (by omega) (by omega)
  simp only [← Bool.not_eq_true, h]
  omega

-- A chunk is a preferred size. Saturate at the other growth frontier
-- whenever the request still fits. Both ends stay word aligned.
def extendTo (after high : Nat) := min high ((after + 65535) / 65536 * 65536)

theorem saturation (h : after ≤ high) (aligned : high % 2048 = 0) :
    after ≤ extendTo after high ∧ extendTo after high ≤ high ∧
    extendTo after high % 2048 = 0 := by
  unfold extendTo
  omega

def growth (low high n result stop back : Nat) (same : Bool) : Bool :=
  same && decide (low+n ≤ high ∧ high % 2048 = 0 ∧ low = result ∧
    high = back ∧ stop = extendTo (low+n) high)

theorem growth_sound (h : growth low high n result stop back same = true) :
    same = true ∧ result+n ≤ stop ∧ stop ≤ back ∧ stop % 2048 = 0 := by
  simp only [growth, Bool.and_eq_true, decide_eq_true_eq] at h
  obtain ⟨eq, room, aligned, rfl, rfl, rfl⟩ := h
  exact ⟨eq, saturation room aligned⟩

-- Both old roots must be marked anew on the final pass. An early abort,
-- a second partial pass or a walk that omits one end cannot witness this.
def exhausted (passes x y : Nat) (writes : List (Nat × Nat))
    (prior : Nat × Nat × Nat) (traces : List (Nat × Nat × Nat × Nat)) : Bool :=
  let c := prior.1
  let d := 3 - c
  decide ((passes = 1 ∨ passes = 2) ∧ x + 8 ≤ y ∧
    writes = [(passes,x+4),(passes,y+4)] ∧
    (c = 1 ∨ c = 2) ∧ prior.2 = (c,c) ∧
    traces = (if passes = 1 then [] else [(1,c,c,c)]) ++ [(0,d,d,d)])

theorem exhausted_sound (h : exhausted passes x y writes prior traces = true) :
    passes = traces.length ∧ (∀ p ∈ [x,y], (passes,p+4) ∈ writes) ∧
    ∃ d, d ≠ prior.1 ∧ (d = 1 ∨ d = 2) ∧
      traces = (if passes = 1 then [] else [(1,prior.1,prior.2.1,prior.2.2)]) ++
        [(0,d,d,d)] := by
  obtain ⟨count, _, rfl, valid, old, rfl⟩ := of_decide_eq_true h
  obtain ⟨color, fresh, _⟩ := flip prior.1 prior.1 valid (Or.inr rfl)
  exact ⟨by rcases count with rfl|rfl <;> rfl, by simp,
         _, Ne.symm fresh, color, by rw [old]⟩

end runs
