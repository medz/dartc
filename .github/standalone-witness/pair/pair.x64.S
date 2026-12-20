.text
.globl exercise
.p2align 4
exercise:
  pushq %r13
  pushq %r12
  pushq %rbx
  testq %rdi,%rdi
  jle .Ldone
  movq %rdi,%r13
.Lnext:
  movl $32,%edi
  call .Ltake
  movq %rax,%r12
  movl $48,%edi
  call .Ltake
  movq %rax,%rbx
  movq %r12,%rdi
  call .Lgive
  movq %rbx,%rdi
  call .Lgive
  decq %r13
  jne .Lnext
.Ldone:
  xorl %eax,%eax
  popq %rbx
  popq %r12
  popq %r13
  ret

.Ltake:
  movq %rdi,%rsi
  addq $16,%rsi
  jc .Lnull
  js .Lnull
  xorl %edi,%edi
  movl $3,%edx
  movl $34,%r10d
  movq $-1,%r8
  xorl %r9d,%r9d
  movl $9,%eax
  syscall
  cmpq $-4095,%rax
  jae .Lnull
  movq %rsi,(%rax)
  addq $16,%rax
  ret
.Lnull:
  xorl %eax,%eax
  ret

.Lgive:
  testq %rdi,%rdi
  je .Lreturn
  subq $16,%rdi
  movq (%rdi),%rsi
  movl $11,%eax
  syscall
.Lreturn:
  ret
.section .note.GNU-stack,"",@progbits
