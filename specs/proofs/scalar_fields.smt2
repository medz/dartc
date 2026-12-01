; Heap fields and SSA values range over arbitrary bit patterns, including
; reference identities. A slot is a pair of allocation and field identities.
(set-logic QF_AUFBV)
(define-sort Word () (_ BitVec 64))
(define-sort Heap () (Array (_ BitVec 128) Word))
(declare-const object Word)
(declare-const field Word)
(declare-const target Word)
(declare-const member Word)
(declare-const written Word)
(declare-const prev Heap)
(declare-const local Word)
(define-fun slot () (_ BitVec 128) (concat object field))
(define-fun address () (_ BitVec 128) (concat target member))
(define-fun equal-field ((h Heap) (v Word)) Bool (= (select h slot) v))
; Allocation initializes references to null. A non-reference has to have
; a reaching store on every path before its first read.
(push)
(assert (not (equal-field (store prev slot (_ bv0 64)) (_ bv0 64))))
(check-sat)
(pop)
; Induction step for any write, including writes to other objects or fields.
(push)
(assert (equal-field prev local))
(define-fun updated () Word
  (ite (and (= object target) (= field member)) written local))
(assert (not (equal-field (store prev address written) updated)))
(check-sat)
(pop)
; On the actual incoming edge the corresponding SSA argument is selected.
; A loop backedge or exceptional edge has the same transfer.
(declare-const take-left Bool)
(declare-const right-heap Heap)
(declare-const right-local Word)
(assert (equal-field prev local))
(assert (equal-field right-heap right-local))
(define-fun joined () Heap (ite take-left prev right-heap))
(push)
(assert (not (equal-field joined (ite take-left local right-local))))
(check-sat)
(pop)
; A merge that always takes the left value admits a counterexample.
(assert (not (equal-field joined local)))
(check-sat)
