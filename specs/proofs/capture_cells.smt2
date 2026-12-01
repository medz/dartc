; One resolved variable in one declaration.
(set-logic QF_UF)
(declare-const late Bool)
(declare-const explicitCapture Bool)
(declare-const delayedCapture Bool)
(declare-const earlierWrite Bool)
(declare-const laterWrite Bool)
(declare-const bodyMayMutate Bool)
(define-fun written () Bool (or earlierWrite laterWrite))

; FunctionBody.isPotentiallyMutatedInScope is scoped to the queried binding.
; Delayed initializers have no FunctionBody and use the declaration's writes.
(assert (=> explicitCapture (= bodyMayMutate written)))
(define-fun declarationCell () Bool
  (and (not late) written (or explicitCapture delayedCapture)))
(define-fun closureCell () Bool
  (and (not late) (or (and explicitCapture bodyMayMutate)
                      (and delayedCapture written))))
(push)
(assert (distinct declarationCell closureCell))
(check-sat) ; unsat
(pop)

; A later loop update has to reach the closure already created.
(push)
(assert (and explicitCapture (not delayedCapture) laterWrite (not earlierWrite)))
(assert (distinct closureCell (and (not late) explicitCapture earlierWrite)))
(check-sat) ; sat
(pop)

; An initializer evaluated on first read also captures its outer variables.
(push)
(assert (and delayedCapture (not explicitCapture)))
(assert (distinct closureCell (and (not late) explicitCapture bodyMayMutate)))
(check-sat) ; sat
(pop)
