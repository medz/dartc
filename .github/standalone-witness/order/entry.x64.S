// Linux x86-64. The fast read-only case has no stack frame. The
// exchanged state 2 keeps the wake obligation through a chain of sleepers.
.text
.hidden gate
.macro publish
  cmpl $0, gate(%rip)
  jne .Lwait
  ret
.endm
.macro choose label
.globl \label
\label:
  movq %rdi, %rax
  addq %rsi, %rax
  cmovsq %rsi, %rax
  publish
.endm
choose step
choose call_step

.globl direct_sum
direct_sum:
  leaq (%rdi,%rsi), %rax
  publish
.globl record_sum
record_sum:
  leaq (%rdi,%rsi), %rax
  publish
.globl narrow_step
narrow_step:
  leal (%rdi,%rsi), %eax
  publish
.Lwait:
  pushq %rbx
  movq %rax, %rbx
  call .Lacquire
  call .Lrelease
  movq %rbx, %rax
  popq %rbx
  ret

.Lacquire:
  leaq gate(%rip), %rdi
  xorl %eax, %eax
  movl $1, %edx
  lock cmpxchgl %edx, (%rdi)
  je .Ldone_lock
.Lclaim:
  movl $2, %eax
  xchgl %eax, (%rdi)
  testl %eax, %eax
  je .Ldone_lock
  movl $128, %esi
  movl $2, %edx
  xorl %r10d, %r10d
  movl $202, %eax
  syscall
  testq %rax, %rax
  je .Lclaim
  cmpq $-4, %rax
  je .Lclaim
  cmpq $-11, %rax
  je .Lclaim
  jmp .Lfailed_lock
.Lrelease:
  leaq gate(%rip), %rdi
  xorl %eax, %eax
  xchgl %eax, (%rdi)
  cmpl $2, %eax
  jne .Ldone_lock
  movl $129, %esi
  movl $1, %edx
  xorl %r10d, %r10d
  movl $202, %eax
  syscall
  testq %rax, %rax
  js .Lfailed_lock
.Ldone_lock:
  ret
.Lfailed_lock:
  pushq %rax
  call abort@PLT

.macro list_entry
  pushq %rbx
  pushq %r12
  pushq %r13
  movq %rdi,%rbx
  call .Lacquire
  movq %rbx,%rdi
  call .Lsum
.endm
.globl list_sum
list_sum:
  list_entry
  movq %rax, %rbx
  jmp .Lfinish
.globl list_sums
list_sums:
  list_entry
  movq %rax, %r13
  leaq 1(%rbx), %rdi
  call .Lsum
  leaq (%r13,%rax), %rbx
.Lfinish:
  call .Lrelease
  movq %rbx, %rax
  popq %r13
  popq %r12
  popq %rbx
  ret
