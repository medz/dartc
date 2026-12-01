; One induction step of restoring the SDK view for a target and TLS provider.
(set-logic ALL)
(define-sort Units () (Seq (_ BitVec 16)))
(declare-datatype File ((missing) (present (units Units))))
(declare-sort Path 0)
(define-sort Files () (Array Path File))
(declare-const original (Array Int Files))
(declare-const restored (Array Int Files))
(declare-const path Path)
(declare-const other Path)
(declare-const earlier Int)
(declare-const current Int)
(assert (and (<= 0 earlier) (< earlier current)))

(declare-const head Units)
(declare-const old Units)
(declare-const middle Units)
(declare-const tail Units)
(define-fun source () File (select (select original earlier) path))
(define-fun target () File (select (select original current) path))
(assert (= source (present (seq.++ head old tail))))
(assert (= target (present (seq.++ head middle tail))))
; The referenced earlier view has already restored the same path.
(assert (= (select (select restored earlier) path) source))
(define-fun base () Units (units (select (select restored earlier) path)))
(define-fun start () Int (seq.len head))
(define-fun replaceTo ((end Int)) Units
  (seq.++ (seq.extract base 0 start) middle
          (seq.extract base end (- (seq.len base) end))))
(define-fun before () Files (select restored current))
(define-fun end () Int (- (seq.len base) (seq.len tail)))
(define-fun after () Files (store before path (present (replaceTo end))))

(push)
(assert (or (< end start) (> end (seq.len base))
            (distinct (select after path) target)
            (and (distinct other path)
                 (distinct (select after other) (select before other)))))
(check-sat) ; unsat
(pop)

; A surrogate pair shares its first unit. The replacement grows by one unit.
; Taking the end from the target length erases the Z from A🙃!Z.
(assert (= head (seq.++ (seq.unit #x0041) (seq.unit #xd83d))))
(assert (= old (seq.unit #xde42)))
(assert (= middle (seq.++ (seq.unit #xde43) (seq.unit #x0021))))
(assert (= tail (seq.unit #x005a)))
(define-fun wrongEnd () Int (- (seq.len (units target)) (seq.len tail)))
(assert (and (<= start wrongEnd) (<= wrongEnd (seq.len base))))
(assert (distinct (present (replaceTo wrongEnd)) target))
(check-sat) ; sat
