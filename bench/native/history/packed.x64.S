.text
.p2align 4
.globl sieve
sieve:
  push %rbx
  push %r12
  push %r13
#ifdef TRIANGLE
  push %r14
#endif
  xor %eax, %eax
  mov $2, %ecx
1:
  cmp %rsi, %rcx
  jg 10f
  mov %rcx, %r8
  shr $6, %r8
  mov (%rdi,%r8,8), %rdx
  not %rdx
  mov $-1, %r9
  shl %cl, %r9
  and $-64, %rcx
  and %r9, %rdx
  jnz 3f
2:
  add $64, %rcx
  cmp %rsi, %rcx
  jg 10f
  inc %r8
  mov (%rdi,%r8,8), %rdx
  xor $-1, %rdx
  jz 2b
3:
  bsf %rdx, %rdx
  add %rdx, %rcx
  mov %rsi, %r9
  sub %rcx, %r9
  jl 10f
#ifdef TRIANGLE
  mov %rcx, %rdx
  imul %rcx, %rdx
  jo 11f
  cmp %rsi, %rdx
  jg 11f
  inc %rax
  mov %rcx, %r14
  lea (%rcx,%rcx), %rbx
  cmp $2, %rcx
  cmove %rcx, %rbx
  mov %rsi, %r9
  sub %rbx, %r9
  lea (%rbx,%rbx), %r8
#else
  lea (%rcx,%rcx), %r8
  cmp %rsi, %r8
  jg 11f
  inc %rax
  mov %r8, %rdx
  mov %rcx, %rbx
#endif
  cmp $56, %rbx
  jg 6f
  xor %r10d, %r10d
  xor %r11d, %r11d
4:
  bts %r10, %r11
  add %rbx, %r10
  cmp $56, %r10
  jle 4b
  lea -63(%rsi), %r12
  cmp %r12, %rdx
  jg 6f
5:
  mov %rdx, %r13
  mov %edx, %ecx
  and $7, %ecx
  shr $3, %r13
  mov %r11, %r8
  shl %cl, %r8
  or %r8, (%rdi,%r13)
  add %r10, %rdx
  cmp %r12, %rdx
  jle 5b
  lea (%rbx,%rbx), %r8
6:
  cmp %r9, %rdx
  jg 8f
7:
  mov %rdx, %r10
  shr $6, %r10
  lea (%rdx,%rbx), %rcx
  mov (%rdi,%r10,8), %r11
  bts %rdx, %r11
  mov %r11, (%rdi,%r10,8)
  mov %rcx, %r10
  shr $6, %r10
  mov (%rdi,%r10,8), %r11
  bts %rcx, %r11
  mov %r11, (%rdi,%r10,8)
  add %r8, %rdx
  cmp %r9, %rdx
  jle 7b
8:
  cmp %rsi, %rdx
  jg 9f
  mov %rdx, %r10
  shr $6, %r10
  mov (%rdi,%r10,8), %r11
  bts %rdx, %r11
  mov %r11, (%rdi,%r10,8)
9:
#ifdef TRIANGLE
  lea 1(%r14), %rcx
#else
  lea 1(%rbx), %rcx
#endif
  jmp 1b
10:
#ifdef TRIANGLE
  pop %r14
#endif
  pop %r13
  pop %r12
  pop %rbx
  ret
11:
#ifdef PHASES
  push %r9
  push %rsi
  push %rdi
  push %rcx
  push %rax
  call start_count
  pop %rax
  pop %rcx
  pop %rdi
  pop %rsi
  pop %r9
#endif
  lea 1(%rax,%r9), %rax
  shr $6, %rsi
  mov $0x5555555555555555, %r9
  mov $0x3333333333333333, %r10
  mov $0x0f0f0f0f0f0f0f0f, %r11
  mov $0x0101010101010101, %r12
  mov %rcx, %r8
  shr $6, %r8
  mov (%rdi,%r8,8), %rdx
  shr %cl, %rdx
  jmp 13f
12:
  mov (%rdi,%r8,8), %rdx
13:
  mov %rdx, %rcx
  shr %rcx
  and %r9, %rcx
  sub %rcx, %rdx
  mov %rdx, %rcx
  shr $2, %rcx
  and %r10, %rdx
  and %r10, %rcx
  add %rcx, %rdx
  mov %rdx, %rcx
  shr $4, %rcx
  add %rcx, %rdx
  and %r11, %rdx
  imul %r12, %rdx
  shr $56, %rdx
  sub %rdx, %rax
  inc %r8
  cmp %rsi, %r8
  jle 12b
  jmp 10b
.section .note.GNU-stack,"",@progbits
