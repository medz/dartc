.text
.hidden gate
.macro acquire
  pushq %rbx
  pushq %r12
  pushq %r13
  movq %rdi, %rbx
  movq %rsi, %r12
  leaq gate(%rip), %rdi
  call pthread_mutex_lock@PLT
.endm

.globl step
step:
  acquire
  jmp .Lchoose
.globl call_step
call_step:
  acquire
.Lchoose:
  addq %r12, %rbx
  cmovsq %r12, %rbx
  jmp .Lrelease
.globl direct_sum
direct_sum:
  acquire
  addq %r12, %rbx
  jmp .Lrelease
.globl record_sum
record_sum:
  acquire
  addq %r12, %rbx
  jmp .Lrelease
.globl narrow_step
narrow_step:
  acquire
  addl %r12d, %ebx
  jmp .Lrelease
.globl list_sum
list_sum:
  acquire
  movq %rbx, %rdi
  call .Lsum
  movq %rax, %rbx
  jmp .Lrelease
.globl list_sums
list_sums:
  acquire
  movq %rbx, %rdi
  call .Lsum
  movq %rax, %r13
  leaq 1(%rbx), %rdi
  call .Lsum
  leaq (%r13,%rax), %rbx
.Lrelease:
  leaq gate(%rip), %rdi
  call pthread_mutex_unlock@PLT
  movq %rbx, %rax
  popq %r13
  popq %r12
  popq %rbx
  ret

.Lsum:
  pushq %rbx
  pushq %r12
  pushq %r13
  xorl %ebx, %ebx
  testq %rdi, %rdi
  jle .Ldone
  movq %rdi, %r12
  shrq $60, %rdi
  jne .Lfailed
  movq %r12, %rdi
  shlq $4, %rdi
  call malloc@PLT
  testq %rax, %rax
  je .Lfailed
  movq %rax, %rdi
  xorl %edx, %edx
  xorl %ecx, %ecx
.Lbuild:
  incq %rcx
  movq %rcx, (%rax)
  movq %rdx, 8(%rax)
  movq %rax, %rdx
  addq $16, %rax
  cmpq %r12, %rcx
  jne .Lbuild
.Lwalk:
  addq (%rdx), %rbx
  movq 8(%rdx), %rdx
  testq %rdx, %rdx
  jne .Lwalk
  call free@PLT
.Ldone:
  movq %rbx, %rax
  popq %r13
  popq %r12
  popq %rbx
  ret
.Lfailed:
  call abort@PLT
.section .note.GNU-stack,"",@progbits
