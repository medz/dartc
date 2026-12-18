.text
.p2align 4
.globl make
make:
  test %rdi, %rdi
  jnz 1f
  mov (%rsi), %rax
  movq $1, (%rax)
  movq $0, 8(%rax)
  movq $0, 16(%rax)
  addq $24, (%rsi)
  ret
1:
  push %r12
  push %r13
  push %r14
  dec %rdi
  mov %rdi, %r12
  mov %rsi, %r13
  call make
  mov %rax, %r14
  mov %r12, %rdi
  mov %r13, %rsi
  call make
  mov (%r13), %rcx
  movq $1, (%rcx)
  mov %r14, 8(%rcx)
  mov %rax, 16(%rcx)
  addq $24, (%r13)
  mov %rcx, %rax
  pop %r14
  pop %r13
  pop %r12
  ret

.p2align 4
.globl count
count:
  push %rbx
  push %r12
  push %r13
  xor %ebx, %ebx
1:
  mov 16(%rdi), %r12
  mov 8(%rdi), %rdi
  inc %rbx
  test %rdi, %rdi
  jz 2f
  test %r12, %r12
  jz 2f
  call count
  add %rax, %rbx
  mov %r12, %rdi
  jmp 1b
2:
  mov %rbx, %rax
  pop %r13
  pop %r12
  pop %rbx
  ret
.section .note.GNU-stack,"",@progbits
