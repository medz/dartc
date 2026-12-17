.text
#ifdef WITNESS
.globl closeLease
.type closeLease,@function
closeLease:
  jmp free@PLT
.size closeLease,.-closeLease
#endif
.globl exercises
.type exercises,@function
exercises:
  pushq %rbx
  pushq %rbp
  pushq %r12
  pushq %r13
  pushq %r14
  pushq %r15
  pushq %rdi
  movq %rsi, %r12
  movq %rdx, %r13
  xorl %ebx, %ebx
  testq %r12, %r12
  jle 2f
1:
  movl $32, %edi
  call malloc@PLT
  movq %rax, %r14
  movl $48, %edi
  call malloc@PLT
  movq %rax, %r15
  movl $16, %edi
  call malloc@PLT
  movq %rax, %rbp
  movq %r14, %rdi
  call *(%rsp)
  movq %r15, %rdi
  call *(%rsp)
  addq %r13, %rbx
  decq %r13
  movq %rbp, %rdi
  call *(%rsp)
  decq %r12
  jne 1b
2:
  movq %rbx, %rax
  addq $8, %rsp
  popq %r15
  popq %r14
  popq %r13
  popq %r12
  popq %rbp
  popq %rbx
  ret
.size exercises,.-exercises
.section .note.GNU-stack,"",@progbits
