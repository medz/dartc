; Classes have distinct unsigned 32-bit numbers. A contiguous set starts at
; first and stops before end, which may be 2^32. Lowering uses 64-bit words.
(set-logic QF_BV)
(declare-const id32 (_ BitVec 32))
(declare-const first32 (_ BitVec 32))
(declare-const length (_ BitVec 64))
(define-fun id () (_ BitVec 64) ((_ zero_extend 32) id32))
(define-fun first () (_ BitVec 64) ((_ zero_extend 32) first32))
(assert (bvule length (bvsub #x0000000100000000 first)))
(define-fun inside () Bool (and (bvule first id) (bvult id (bvadd first length))))
(assert (not (= inside (bvult (bvsub id first) length))))
(check-sat)
(reset-assertions)
; A signed comparison accepts IDs below first after subtraction.
(assert (= id32 #x00000000))
(assert (= first32 #x00000001))
(assert (= length #x0000000000000002))
(assert (not (= inside (bvslt (bvsub id first) length))))
(check-sat)
