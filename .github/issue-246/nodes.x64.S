.text
.p2align 4
.globl build_and_sum
build_and_sum:
  xor %eax, %eax
  test %rdx, %rdx
  jle .Lend
  xor %ecx, %ecx
  xor %r8d, %r8d
.Lmake:
  cmp %rdi, %rsi
  je .Lfull
  inc %rcx
  movq $1, (%rdi)
  mov %rcx, 8(%rdi)
  mov %r8, 16(%rdi)
  mov %rdi, %r8
  add $24, %rdi
  cmp %rdx, %rcx
  jl .Lmake
.Lread:
  add 8(%r8), %rax
  mov 16(%r8), %r8
  test %r8, %r8
  jne .Lread
.Lend:
  ret
.Lfull:
  mov $-1, %rax
  ret
.section .note.GNU-stack,"",@progbits
