; Between two polls, every traversed edge goes to a strictly higher block.
; By induction after k edges the block rank is at least k.
(set-logic QF_LIA)
(declare-const k Int)
(declare-const rank Int)
(declare-const next Int)
; The induction step.
(push)
(assert (>= rank k))
(assert (> next rank))
(assert (< next (+ k 1)))
(check-sat)
(pop)
; A path containing n edges cannot fit in n blocks ranked 0 through n-1.
(declare-const n Int)
(assert (> n 0))
(assert (>= rank n))
(assert (< rank n))
(check-sat)
