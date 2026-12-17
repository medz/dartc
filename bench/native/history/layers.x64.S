.text
.p2align 4
.globl make
make:
  mov %edi, %ecx
  mov $24, %edx
  shl %cl, %rdx
  add %rsi, %rdx
  mov %rsi, %rax
  pxor %xmm0, %xmm0
  xor %ecx, %ecx
1:
  movdqu %xmm0, (%rax)
  mov %rcx, 16(%rax)
  add $24, %rax
  cmp %rdx, %rax
  jne 1b
  sub $24, %rax
  cmp %rsi, %rax
  je 3f
2:
  mov %rcx, 24(%rax)
  mov %rsi, 32(%rax)
  lea 24(%rsi), %rdx
  mov %rdx, 40(%rax)
  add $24, %rax
  add $48, %rsi
  cmp %rsi, %rax
  jne 2b
3:
  ret

.p2align 4
.globl count
count:
#ifdef FOLD
  mov $1, %eax
  mov 8(%rdi), %rdi
  test %rdi, %rdi
  je 2f
1:
  mov 8(%rdi), %rdi
  lea 1(%rax,%rax), %rax
  test %rdi, %rdi
  jne 1b
2:
  ret
.section .note.GNU-stack,"",@progbits
#elif defined(GROUPS)
  mov 8(%rdi), %rdx
  mov $1, %eax
  test %rdx, %rdx
  je 2f
1:
  mov -16(%rdi), %rcx
  mov -40(%rdi), %rsi
  sub $48, %rdi
  test %rcx, %rcx
  cmovne %rcx, %rdx
  test %rsi, %rsi
  cmovne %rsi, %rdx
  add $2, %rax
  cmp %rdx, %rdi
  jne 1b
2:
  ret
.section .note.GNU-stack,"",@progbits
#else
  mov %rdi, %rdx
  xor %eax, %eax
1:
  mov 8(%rdi), %rcx
  test %rcx, %rcx
  cmovne %rcx, %rdx
  inc %rax
  cmp %rdx, %rdi
  lea -24(%rdi), %rdi
  jne 1b
  ret
.section .note.GNU-stack,"",@progbits
#endif
