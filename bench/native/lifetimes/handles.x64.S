.text
#ifdef PROPERTIES
.globl lookup
.type lookup,@function
lookup:
  movq %rdi, %rax
  testq %rax, %rax
  jz 2f
#ifdef REUSE
  xorl %edx, %edx
#endif
1:
#ifdef REUSE
  movq (%rax), %rcx
  cmpq %rsi, %rcx
  je 2f
  testq %rcx, %rcx
  cmovz %rax, %rdx
#else
  cmpq %rsi, (%rax)
  je 2f
#endif
  movq 16(%rax), %rax
  testq %rax, %rax
  jnz 1b
#ifdef REUSE
  movq %rdx, %rax
#endif
2:
  ret
.size lookup, .-lookup
#else
#ifdef EVENTS
.globl detach
.type detach,@function
detach:
  movq %rdi, %rax
  xorl %edx, %edx
  testq %rdi, %rdi
  jz 5f
1:
  movq 8(%rdi), %rcx
  cmpq %rsi, (%rdi)
  jne 3f
  testq %rdx, %rdx
  jz 2f
  movq %rcx, 8(%rdx)
  jmp 4f
2:
  movq %rcx, %rax
  jmp 4f
3:
  movq %rdi, %rdx
4:
  movq %rcx, %rdi
  testq %rdi, %rdi
  jnz 1b
5:
  ret
.size detach, .-detach
#endif

.globl respond
.type respond,@function
respond:
  xorl %eax, %eax
  testq %rdi, %rdi
  cmovg %rdi, %rax
  addq %rdi, %rax
  ret
.size respond, .-respond
#endif
.section .note.GNU-stack,"",@progbits
