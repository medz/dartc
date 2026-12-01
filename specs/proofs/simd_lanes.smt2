; Every signed input word contributes only its low 32 bits to its own lane.
(set-logic QF_BV)
(declare-const x (_ BitVec 64))
(declare-const y (_ BitVec 64))
(define-fun pack ((a (_ BitVec 64)) (b (_ BitVec 64))) (_ BitVec 64)
  (bvor (bvand a #x00000000ffffffff) (bvshl b #x0000000000000020)))
(define-fun lanes () (_ BitVec 64) (pack x y))
(assert (or
  (distinct ((_ sign_extend 32) ((_ extract 31 0) lanes))
            ((_ sign_extend 32) ((_ extract 31 0) x)))
  (distinct (bvashr lanes #x0000000000000020)
            ((_ sign_extend 32) ((_ extract 31 0) y)))))
(check-sat)
