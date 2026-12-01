; For one allocated buffer, h counts armed heap finalizers, m owning message
; records, and f calls of free. Ignore transient states within an atomic move.
(set-logic QF_LIA)
(declare-const h Int)
(declare-const m Int)
(declare-const f Int)
(declare-const H Int)
(declare-const M Int)
(declare-const F Int)
(define-fun owned ((x Int) (y Int) (z Int)) Bool
  (and (>= x 0) (>= y 0) (>= z 0) (= (+ x y z) 1)))
(define-fun unchanged () Bool (and (= H h) (= M m) (= F f)))
(define-fun send () Bool
  (and (> h 0) (= H (- h 1)) (= M (+ m 1)) (= F f)))
(define-fun receive () Bool
  (and (> m 0) (= H (+ h 1)) (= M (- m 1)) (= F f)))
(define-fun release-heap () Bool
  (and (> h 0) (= H (- h 1)) (= M m) (= F (+ f 1))))
(define-fun discard-message () Bool
  (and (> m 0) (= H h) (= M (- m 1)) (= F (+ f 1))))
; fromList arms one finalizer. Invalid graphs leave the state unchanged.
; Successful sends move ownership, native-port sends consume the buffer.
; Both materialization and native finalization release a heap-owned buffer.
(assert (or (not (owned 1 0 0))
            (and (owned h m f)
                 (or unchanged send receive release-heap discard-message)
                 (not (owned H M F)))))
(check-sat)
