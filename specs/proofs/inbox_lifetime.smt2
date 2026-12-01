; Isolate port IDs are not reused during the execution under consideration.
; Times order atomic events. Pick any sender that finds the port before
; teardown withdraws it. The registry and inbox are independent mutexes.
(set-logic QF_LIA)
(declare-const lookup Int)
(declare-const releaseRegistry Int)
(declare-const takeInbox Int)
(declare-const releaseInbox Int)
(declare-const withdraw Int)
(declare-const drain Int)
(declare-const releaseDrained Int)
(declare-const freeInbox Int)
(assert (< lookup releaseRegistry))
(assert (< lookup takeInbox))
(assert (< takeInbox releaseInbox))
; Withdrawal cannot run inside the sender's registry critical section.
(assert (< releaseRegistry withdraw))
(assert (< withdraw drain releaseDrained freeInbox))
; The sender's and closer's inbox critical sections cannot overlap.
(assert (or (< releaseInbox drain) (< releaseDrained takeInbox)))
; Seek release of memory while this sender can still use it.
(assert (< freeInbox releaseInbox))

(push 1)
; The sender acquires the inbox mutex before releasing the registry mutex.
(assert (< takeInbox releaseRegistry))
(check-sat) ; unsat
(pop 1)

; Mutation: looking up the address and releasing the registry before taking
; the inbox lock admits a schedule that frees the address before the sender.
(assert (< releaseRegistry takeInbox))
(check-sat) ; sat
