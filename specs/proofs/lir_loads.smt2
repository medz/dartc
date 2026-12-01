; A cached value is the load of a width at a fixed address on every path
; admitted by the pass. Model the value at that address as an arbitrary word.
(set-logic QF_BV)
(declare-const memory (_ BitVec 64))
(declare-const cached (_ BitVec 64))
(declare-const next-memory (_ BitVec 64))
(declare-const next-cache (_ BitVec 64))
(declare-const known Bool)
(declare-const next-known Bool)
(define-fun invariant () Bool (=> known (= memory cached)))
(define-fun record-load () Bool
  (and next-known (= next-cache memory) (= next-memory memory)))
(define-fun no-write () Bool
  (and (= next-known known) (= next-cache cached) (= next-memory memory)))
; A store, call, allocation, or a block with no unique known predecessor
; discards the entry. The new memory value is unconstrained.
(define-fun barrier () Bool (not next-known))
(assert invariant)
(assert (or record-load no-write barrier))
(assert next-known)
(assert (not (= next-memory next-cache)))
(check-sat)
