.text
.globl combine
.type combine,@function
combine:
#ifdef SELECT
  movq %rdi, %rax
  addq %rsi, %rax
  cmovsq %rsi, %rax
#else
  leaq (%rdi,%rsi), %rax
#endif
  ret
.size combine, .-combine
.section .note.GNU-stack,"",@progbits
