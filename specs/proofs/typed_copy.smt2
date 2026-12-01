; A chunk is read in full, then written. Addresses are integers within the
; valid, non-wrapping byte ranges provided by each list. For storage with a
; shared base an offset comparison orders the same addresses.
(set-logic QF_LIA)
(declare-const src Int)
(declare-const dst Int)
(declare-const count Int)
(declare-const at Int)
(declare-const width Int)
(declare-const byte Int)
(assert (> width 0))
(assert (and (<= 0 at) (<= (+ at width) count)))
; Select any byte of the source chunk that is about to be read.
(assert (and (<= (+ src at) byte) (< byte (+ src at width))))
; Did some earlier chunk already write that byte?
(define-fun overwritten ((backward Bool)) Bool
  (ite backward
    (and (<= (+ dst at width) byte) (< byte (+ dst count)))
    (and (<= dst byte) (< byte (+ dst at)))))
(push)
(assert (overwritten (< src dst)))
(check-sat)
(pop)
; Equal list-relative offsets can designate different physical addresses.
; A forward copy from 0 to 2 can overwrite a byte needed later.
(assert (and (= src 0) (= dst 2) (= count 6) (= width 1)))
(assert (overwritten false))
(check-sat)
