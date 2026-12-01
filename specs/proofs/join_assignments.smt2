; Stable uniqueness and filtering commute when scope is fixed for one join.
(set-logic ALL)
(declare-sort Binding 0)
(define-sort Members () (Array Binding Bool))
(declare-const scope Members)
(declare-const seen Members)
(declare-const kept Members)
(declare-const x Binding)
(declare-const oldOrder (Seq Binding))
(declare-const newOrder (Seq Binding))
(assert (= kept ((_ map and) seen scope)))
(assert (= oldOrder newOrder))

; The old loop filters, then inserts. The new set inserts, then filters.
(define-fun live () Bool (select scope x))
(define-fun addOld () Bool (and live (not (select kept x))))
(define-fun addNew () Bool (and (not (select seen x)) live))
(define-fun moreSeen () Members (store seen x true))
(define-fun moreKept () Members (ite live (store kept x true) kept))
(define-fun appendIf ((order (Seq Binding)) (add Bool)) (Seq Binding)
  (ite add (seq.++ order (seq.unit x)) order))
(push)
(assert (or (distinct moreKept ((_ map and) moreSeen scope))
            (distinct (appendIf oldOrder addOld) (appendIf newOrder addNew))))
(check-sat) ; unsat
(pop)

; Even for the same written binding, another join can have a different scope.
; Reusing the previous block's inputs would omit a newly in-scope binding.
(declare-const nextScope Members)
(assert (not (select seen x)))
(assert (not live))
(assert (select nextScope x))
(assert (distinct addOld (and (not (select seen x)) (select nextScope x))))
(check-sat) ; sat
