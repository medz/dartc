.text
.p2align 4
.globl sieve
sieve:
  mov $2, %ecx
  xor %eax, %eax
  cmp %rsi, %rcx
  jg 4f
1:
  cmpb $0, (%rdi,%rcx)
  jne 3f
  inc %rax
  lea (%rcx,%rcx), %rdx
  cmp %rsi, %rdx
  jg 3f
2:
  movb $1, (%rdi,%rdx)
  add %rcx, %rdx
  cmp %rsi, %rdx
  jle 2b
3:
  inc %rcx
  cmp %rsi, %rcx
  jle 1b
4:
  ret
.section .note.GNU-stack,"",@progbits
