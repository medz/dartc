; One arbitrary call position in the structural key of a mixin body. Label
; records its local HIR, including the number and positions of direct calls.
(set-logic ALL)
(declare-sort Node 0)
(declare-sort Label 0)
(declare-sort Site 0)
(declare-fun body (Node) Label)
(declare-fun calls (Node Site) Node)
(declare-fun rep (Node) Node)
(declare-datatype Key ((key (member Node) (operations Label) (target Node))))
(define-fun refined ((f Node) (i Site)) Key
  (key (rep f) (body f) (rep (calls f i))))

(declare-const original Node)
(declare-const shared Node)
(declare-const site Site)
(define-fun old-next () Node (calls original site))
(define-fun new-next () Node (rep (calls shared site)))

; Each group chooses its first member, which represents itself.
(assert (forall ((x Node)) (= (rep (rep x)) (rep x))))
; At the fixed point, comparing the full keys cannot split a group, so
; their projections at this arbitrary call position compare equal.
(assert (=> (= (rep original) (rep shared))
            (= (refined original site) (refined shared site))))

; At entry the original and the chosen representative agree on their group.
(push)
(assert (distinct (rep original) (rep (rep original))))
(check-sat)
(pop)

; Each related pair has the same observations. Taking an arbitrary call
; preserves the relation even after redirecting it in the shared program.
(assert (= (rep original) (rep shared)))
(assert (or (distinct (body original) (body shared))
            (distinct (rep old-next) (rep new-next))))
(check-sat)
