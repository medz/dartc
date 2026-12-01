; A slot overwrite preserves coverage of all edges from old to young.
(set-logic QF_AUFLIA)
(declare-const owner Int)
(declare-const slot Int)
(declare-const value Int)
(declare-const x Int)
(declare-const i Int)
(declare-const fields (Array Int (Array Int Int)))
(declare-const old (Array Int Bool))
(declare-const remembered (Array Int Bool))
(define-fun covered ((graph (Array Int (Array Int Int))) (sources (Array Int Bool))) Bool
  (=> (and (select old x) (not (select old (select (select graph x) i))))
      (select sources x)))
(define-fun after () (Array Int (Array Int Int))
  (store fields owner (store (select fields owner) slot value)))
(define-fun recorded () (Array Int Bool)
  (store remembered owner (or (select remembered owner) (select old owner))))
(assert (covered fields remembered))
(push)
(assert (not (covered after recorded)))
(check-sat) ; unsat for an arbitrary source and slot
(pop)
(push)
(assert (not (covered after remembered)))
(check-sat) ; sat if the store omits the barrier
(pop)

; Take one step of any path from a strong root after the worklist is drained.
(declare-const y Int)
(declare-fun traced (Int) Bool)
(define-fun kept ((v Int)) Bool (or (select old v) (traced v)))
(assert (= y (select (select fields x) i)))
; Tracing a young object, or scanning a remembered source, visits each young target.
(assert (=> (and (not (select old y)) (or (traced x) (select remembered x)))
            (traced y)))
(assert (kept x))
(assert (not (kept y)))
(check-sat) ; unsat
