.text
.globl exercise
.type exercise,@function
exercise:
  pushq %rbx
  pushq %r12
  pushq %r13
  pushq %r14
  pushq %r15
  movq %rdi, %rbx
  movq %rsi, %r12
  movq $1, (%r12)
  movq %rdx, 8(%r12)
  movl $32, %edi
  call malloc@PLT
  movq %rax, %r13
  movl $48, %edi
  call malloc@PLT
  movq %rax, %r14
  movq (%rbx), %r15
  movq $2, 16(%r12)
  movq %r12, 24(%r12)
  movq %r12, 32(%r12)
  movq %rbx, 40(%r12)
  movq %r15, 48(%r12)
  movq %r13, 56(%r12)
  movq $32, 64(%r12)
  leaq 16(%r12), %rax
  movq 32(%rbx), %rdx
  movq %rax, (%rdx)
  addq $8, %rdx
  movq %rdx, 32(%rbx)
  addq $32, 8(%rbx)
  movl $16, %edi
  call malloc@PLT
  movq $2, 72(%r12)
  movq %r12, 80(%r12)
  movq $0, 88(%r12)
  movq %rbx, 96(%r12)
  movq %r15, 104(%r12)
  movq %rax, 112(%r12)
  movq $16, 120(%r12)
  movq $2, 128(%r12)
  movq %r12, 136(%r12)
  movq %r12, 144(%r12)
  movq %rbx, 152(%r12)
  movq %r15, 160(%r12)
  movq %r14, 168(%r12)
  movq $48, 176(%r12)
  movq 32(%rbx), %r9
  leaq 72(%r12), %rax
  leaq 128(%r12), %rdx
  movq %rax, (%r9)
  movq %rdx, 8(%r9)
  addq $16, %r9
  movq 8(%rbx), %rdx
  addq $64, %rdx
  movq 24(%rbx), %r8
  movq %r8, %r10
  movq %r8, %r11
1:
  movq (%r10), %rdi
  addq $8, %r10
  movq 16(%rdi), %rsi
  cmpq %rsi, %r12
  jne 3f
  cmpq %rbx, 24(%rdi)
  jne 4f
  subq 48(%rdi), %rdx
  xorl %eax, %eax
  movq %rax, 8(%rdi)
  movq %rax, 32(%rdi)
  movq %rax, 48(%rdi)
2:
  cmpq %r9, %r10
  jne 1b
  movq %rdx, 8(%rbx)
  movq %r8, 24(%rbx)
  movq %r11, 32(%rbx)
  movq %r13, %rdi
  call free@PLT
  movq %r14, %rdi
  call free@PLT
  movq 8(%r12), %rax
  popq %r15
  popq %r14
  popq %r13
  popq %r12
  popq %rbx
  ret
3:
  testq %rsi, %rsi
  jne 4f
  movq (%r8), %rcx
  movq %rcx, (%r11)
  movq %rdi, (%r8)
  addq $8, %r8
  addq $8, %r11
  jmp 2b
4:
  movq %rdi, (%r11)
  addq $8, %r11
  jmp 2b
.size exercise, .-exercise
.section .note.GNU-stack,"",@progbits
