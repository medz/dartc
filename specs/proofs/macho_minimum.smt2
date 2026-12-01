; A positive Mach-O segment ending at a representable file offset occupies
; at least one page after the image writer rounds its length up.
(set-logic QF_BV)
(declare-const n (_ BitVec 64))
(assert (bvugt n #x0000000000000000))
(assert (bvule n #x7fffffffffffc000))
(define-fun aligned () (_ BitVec 64)
  (bvand (bvadd n #x0000000000003fff) #xffffffffffffc000))
(assert (bvult aligned #x0000000000004000))
(check-sat)
