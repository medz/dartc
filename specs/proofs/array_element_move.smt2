; An element load gave the very referent now being stored; both it and the destination are live.
(set-logic QF_UF)
(declare-const owner-old-at-read Bool)
(declare-const value-old-at-read Bool)
(declare-const remembered-at-read Bool)
(declare-const full-next-at-read Bool)
(declare-const collected Bool)
(declare-const remembered-at-write Bool)
(declare-const full-next-at-write Bool)
(declare-const owner-old-at-write Bool)
(declare-const value-old-at-write Bool)
; With no collection, age is unchanged; neither a queued owner nor a forced full trace can be forgotten.
(assert (=> (not collected)
            (and (= owner-old-at-read owner-old-at-write)
                 (= value-old-at-read value-old-at-write)
                 (=> remembered-at-read remembered-at-write)
                 (=> full-next-at-read full-next-at-write))))
; Every live young referent survives a collection as old.
(assert (=> collected value-old-at-write))
; A missed edge is an old to young store that the next nursery-only trace can miss.
(define-fun missed () Bool
  (and owner-old-at-write (not value-old-at-write)
       (not remembered-at-write) (not full-next-at-write)))
(push)
; Loading the referent from this owner witnesses a strong edge before the store.
(assert (=> (and owner-old-at-read (not value-old-at-read))
            (or remembered-at-read full-next-at-read)))
(assert missed)
(check-sat)
(pop)
; A load from a different owner supplies no such witness.
(assert missed)
(check-sat)
