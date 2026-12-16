namespace allocation

def little (v : Nat) : List Nat :=
  [v % 256, v / 256 % 256, v / 65536 % 256, v / 16777216 % 256]

-- Arguments are X0/X1 or EDI/ESI. The linker supplies the displacement.
def tag (arm : Bool) (n : Nat) : List Nat :=
  if arm then [0xd2800000 + 32 * n] else [0xbf] ++ little n

def argument (arm : Bool) (r v : Nat) : List Nat :=
  if arm then [0xd2800000 + 32 * v + r] else [0xb8 + r] ++ little v

def call (arm : Bool) : List Nat :=
  if arm then [0x94000000] else [0xe8,0,0,0,0]

def size (fields : Nat) := max 2 (fields + 1) * 8

-- A fixed instance passes its aligned byte size. An array passes its
-- length to the element-specific allocator. Both sites have two arguments.
def site (arm array : Bool) (n root : Nat) (arrayTarget : Bool)
    (pc : Nat) (code roots : List Nat) : Bool :=
  let args := tag arm (if array then 3 else n + 4) ++
    argument arm (if arm then 1 else 6) (if array then n else size n)
  decide (arrayTarget = array ∧ code = args ++ call arm ∧
    pc = code.length * (if arm then 4 else 1) ∧ roots = [root,0])

theorem site_sound {arm array n root arrayTarget pc code roots}
    (ok : site arm array n root arrayTarget pc code roots = true) :
    arrayTarget = array ∧
    code = tag arm (if array then 3 else n + 4) ++
      argument arm (if arm then 1 else 6) (if array then n else size n) ++ call arm ∧
    pc = (if arm then 12 else 15) ∧ roots = [root,0] := by
  simp only [site, decide_eq_true_eq] at ok
  obtain ⟨rfl, rfl, rfl, rfl⟩ := ok
  cases arm <;> simp [tag, argument, little, call]

end allocation
