import Std

namespace relocations

structure Relocation where
  offset : Nat
  kind : String
  symbol : String
  addend : Nat
  deriving DecidableEq

-- Unsigned offset loads and stores use imm12 in units of the access size.
def unit (word : Nat) : Nat :=
  if word &&& 0x04800000 = 0x04800000 then 16 else 2 ^ (word >>> 30)

def imm (word : Nat) : Nat := word / 1024 % 4096

def clear (word : Nat) : Nat := word / 4194304 * 4194304 + word % 1024

def accepts (symbol : String) (pageSite useSite source normalized address linked : Nat)
    (high low : Relocation) : Bool :=
  decide (source &&& 0x3b000000 = 0x39000000 ∧
    high = ⟨pageSite, "page21", symbol, 0⟩ ∧
    low = ⟨useSite, "pageOffset12", symbol, imm source * unit source⟩ ∧
    normalized = clear source ∧ clear linked = normalized ∧
    imm linked * unit linked = address % 4096 + low.addend)

-- The relocation replaces exactly the scaled immediate. The linked word
-- reaches the original address even when the displacement exceeds one page.
theorem accepted_address {symbol pageSite useSite source normalized address linked high low}
    (h : accepts symbol pageSite useSite source normalized address linked high low = true) :
    high = ⟨pageSite, "page21", symbol, 0⟩ ∧
    low = ⟨useSite, "pageOffset12", symbol, imm source * unit source⟩ ∧
    imm normalized = 0 ∧ source = normalized + imm source * 1024 ∧
    linked = normalized + imm linked * 1024 ∧
    address / 4096 * 4096 + imm linked * unit linked = address + imm source * unit source := by
  simp only [accepts, decide_eq_true_eq] at h
  obtain ⟨_, page, use, rfl, cleared, scaled⟩ := h
  refine ⟨page, use, ?_, ?_, ?_, ?_⟩
  · unfold imm clear
    omega
  · unfold imm clear
    omega
  · rw [← cleared]
    unfold imm clear
    omega
  · rw [scaled, use]
    simp only
    omega

end relocations
