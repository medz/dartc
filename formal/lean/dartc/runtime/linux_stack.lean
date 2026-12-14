import Std

namespace linuxStack

inductive Failure where
  | ok | limit | openFile | query | attributes | stack
  deriving DecidableEq

structure Input where
  frame : Nat
  soft : Nat
  lo : Nat
  hi : Nat
  page : Nat
  fd : Nat
  pthread : Nat
  fault : Failure

def Input.attempt (s : Input) : Bool :=
  decide (s.fault ≠ .limit ∧ 0 < s.soft ∧ s.soft ≤ s.frame)

def Input.opened (s : Input) := s.attempt && s.fault != .openFile

def Input.base (s : Input) := s.hi - s.soft / s.page * s.page

def Input.usable (s : Input) :=
  s.opened && decide (s.fault ≠ .query ∧ s.base ≤ s.lo ∧ s.lo ≤ s.frame ∧ s.frame < s.hi)

-- Addresses and the caller's fd are observed at each actual transfer.
-- The simulated pthread handle and path are distinct from the frame.
abbrev Call := String × List Nat

def request (s : Input) : List Nat := [104, 16, s.frame - s.soft, 0, 0, 0]

def fallback (s : Input) : List Call :=
  if s.usable then [] else
  [("pthread_self", []), ("pthread_getattr_np", [23, s.frame])] ++
  if s.fault = .attributes then [("abort",[])] else
  [("pthread_attr_getstack",[s.frame, s.frame+64, s.frame+72]),
   ("pthread_attr_destroy",[s.frame])] ++
  if s.fault = .stack then [("abort",[])] else []

def events (s : Input) : List Call :=
  [("getrlimit",[3,s.frame])] ++
  (if s.attempt then [("open",[1024, 0x80000])] else []) ++
  (if s.opened then [("ioctl",[s.fd, 0xc0686611, s.frame]), ("close",[s.fd])] else []) ++
  fallback s

def accepts (s : Input) (calls : List Call) (args : List Nat) (result : Option Nat) : Bool :=
  decide (0 < s.page ∧ s.frame < 2^63 ∧ s.hi < 2^63 ∧
    calls = events s ∧ args = (if s.opened then request s else []) ∧
    result = (if s.usable then some s.base else
      if s.fault = .attributes ∨ s.fault = .stack then none else some s.pthread))

-- With COVERING_OR_NEXT_VMA the first mapping at the probe contains the
-- frame. The interval from the probe to that mapping has no other VMA.
-- The returned lower bound lies inside that interval. Even an unaligned
-- limit never authorizes a larger interval than the soft limit.
theorem bound (h : accepts s calls args result = true) (hit : s.usable = true) :
    args = request s ∧ result = some s.base ∧ s.frame - s.soft ≤ s.base ∧
    s.base ≤ s.lo ∧ s.lo ≤ s.frame ∧ s.frame < s.hi ∧ s.hi - s.base ≤ s.soft := by
  obtain ⟨_, _, _, _, input, r⟩ := of_decide_eq_true h
  simp only [hit, ite_true] at r
  obtain ⟨file, valid⟩ := Bool.and_eq_true_iff.mp hit
  simp only [file, ite_true] at input
  obtain ⟨_, lo, atFrame, hi⟩ := of_decide_eq_true valid
  have fits := Nat.div_mul_le_self s.soft s.page
  refine ⟨input, r, ?_, lo, atFrame, hi, ?_⟩ <;> unfold Input.base <;> omega

theorem fallback_sound (h : accepts s calls args result = true) (miss : s.usable = false) :
    result = (if s.fault = .attributes ∨ s.fault = .stack then none else some s.pthread) := by
  obtain ⟨_, _, _, _, _, r⟩ := of_decide_eq_true h
  simpa [miss] using r

theorem release (h : accepts s calls args result = true) :
    calls.count ("close",[s.fd]) = (if s.opened then 1 else 0) ∧
    calls.count ("pthread_attr_destroy",[s.frame]) =
      (if !s.usable && s.fault != .attributes then 1 else 0) := by
  obtain ⟨_, _, _, rfl, _, _⟩ := of_decide_eq_true h
  unfold events fallback
  cases s.attempt <;> cases s.opened <;> cases s.usable <;>
    cases s.fault <;> simp

-- MOV EAX,imm32 immediately before the variadic call. The two kernel
-- requests have only word arguments. The encoding also admits vector args.
def count (code : List Nat) (vectors : Nat) : Bool :=
  decide (vectors ≤ 8 ∧ code = [0xb8,vectors,0,0,0,0xe8])

theorem count_sound (h : count code vectors = true) :
    code[1]? = some vectors ∧ vectors < 256 := by
  obtain ⟨small,rfl⟩ := of_decide_eq_true h
  exact ⟨rfl, by omega⟩

end linuxStack
