.bss
.balign 16
.Ltable: .zero 4112
.text
.global take, give
.p2align 4
take:
  cmpq $64,%rdi
  ja .Llarge
  movq .Ltable(%rip),%rax
  movq %rax,%rcx
  notq %rcx
  bsfq %rcx,%rcx
  je .Llarge
  btsq %rcx,%rax
  movq %rax,.Ltable(%rip)
  salq $6,%rcx
  leaq .Ltable+16(%rip),%rax
  addq %rcx,%rax
  ret
.Llarge:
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

give:
  testq %rdi,%rdi
  je .Lreturn
  leaq .Ltable+16(%rip),%rax
  movq %rdi,%rcx
  subq %rax,%rcx
  cmpq $4096,%rcx
  jae .Lmapped
  shrq $6,%rcx
  btrq %rcx,.Ltable(%rip)
  ret
.Lmapped:
  subq $16,%rdi
  movq (%rdi),%rsi
  movl $11,%eax
  syscall
.Lreturn:
  ret
.section .note.GNU-stack,"",@progbits
