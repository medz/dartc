.text
.p2align 4
.globl sieve
sieve:
  mov $2, %ecx
  xor %eax, %eax
  movabs $0x0101010101010101, %r8
  lea -7(%rsi), %r9
1:
  cmp %r9, %rcx
  jg 5f
  mov (%rdi,%rcx), %rdx
  not %rdx
  and %r8, %rdx
  jne 2f
  add $8, %rcx
  jmp 1b
2:
  bsf %rdx, %rdx
  shr $3, %rdx
  add %rdx, %rcx
3:
#ifdef PAIRS
  lea (%rcx,%rcx), %r10
  cmp %rsi, %r10
  jg 8f
  inc %rax
  mov %r10, %rdx
#ifdef MASKS
  cmp $4, %rcx
  jg 15f
  mov $16, %r8d
  movabs $0x0000000100000001, %r10
  je 11f
  cmp $2, %rcx
  movabs $0x0001000100010001, %r10
  je 11f
  mov $18, %r8d
  movabs $0x0001000001000001, %r10
  movabs $0x0100000100000100, %r11
  jmp 12f
11:
  mov %r10, %r11
12:
  lea -15(%rsi), %r9
  cmp %r9, %rdx
  jg 14f
13:
  or %r10, (%rdi,%rdx)
  or %r11, 8(%rdi,%rdx)
  add %r8, %rdx
  cmp %r9, %rdx
  jle 13b
14:
  movabs $0x0101010101010101, %r8
  lea -7(%rsi), %r9
  lea (%rcx,%rcx), %r10
  cmp %rsi, %rdx
  jg 6f
15:
#endif
  lea (%rdx,%rcx), %r11
  cmp %rsi, %r11
  jg 10f
4:
  movb $1, (%rdi,%rdx)
  movb $1, (%rdi,%r11)
  add %r10, %rdx
  add %r10, %r11
  cmp %rsi, %r11
  jle 4b
  cmp %rsi, %rdx
  jg 6f
10:
  movb $1, (%rdi,%rdx)
#else
  inc %rax
  lea (%rcx,%rcx), %rdx
  cmp %rsi, %rdx
  jg 6f
4:
  movb $1, (%rdi,%rdx)
  add %rcx, %rdx
  cmp %rsi, %rdx
  jle 4b
#endif
6:
  inc %rcx
  jmp 1b
5:
  cmp %rsi, %rcx
  jg 7f
  cmpb $0, (%rdi,%rcx)
  je 3b
  inc %rcx
  jmp 5b
#ifdef PAIRS
8:
  lea 1(%rax,%rsi), %rax
  sub %rcx, %rax
9:
  cmp %r9, %rcx
  jg 10f
  mov (%rdi,%rcx), %rdx
  add $8, %rcx
  imul %r8, %rdx
  shr $56, %rdx
  sub %rdx, %rax
  jmp 9b
10:
  cmp %rsi, %rcx
  jg 7f
  movzbl (%rdi,%rcx), %edx
  inc %rcx
  sub %rdx, %rax
  jmp 10b
#endif
7:
  ret
.section .note.GNU-stack,"",@progbits
