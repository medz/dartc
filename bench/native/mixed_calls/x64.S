.text
#ifdef STATE
.globl accrue
accrue:
  mov %rdi,%rax
  shl $5,%rax
  sub %rdi,%rsi
  add %rsi,%rax
  and $0xffffff,%eax
  ret
#elif defined(COLLECT)
.globl read_value
read_value:
  mov %rdi,%rax
  test %rax,%rax
  je 1f
  mov 8(%rax),%rax
1:ret
#elif defined(WORKERS)
.globl mix
mix:
  mov %rsi,%rax
  test %rdi,%rdi
  jle 1f
2:lea 1(%rax,%rax,2),%eax
  movzbl %al,%eax
  dec %rdi
  jne 2b
1:ret
#endif
#ifndef WORKERS
.globl run
run:
#if defined(STATE) || defined(COLLECT)
  push %r12
  push %r13
  push %r14
  mov %rdi,%r12
  xor %r13d,%r13d
  xor %r14d,%r14d
#ifdef COLLECT
  push %r15
  push %rbx
  xor %ebx,%ebx
#endif
  test %r12,%r12
  jle 3f
2:
#ifdef STATE
  mov %r13,%rdi
  call step
  add %rax,%r14
  inc %r13
#else
  xor %r15d,%r15d
  test $63,%r13b
  cmovne %rbx,%r15
  mov %r15,%rdi
  inc %r13
  mov %r13,%rsi
  call push
  mov %rax,%rbx
  add 8(%rbx),%r14
  test %r15,%r15
  je 4f
  add 8(%r15),%r14
4:
#endif
  cmp %r12,%r13
  jl 2b
3:mov %r14,%rax
#ifdef COLLECT
  pop %rbx
  pop %r15
#endif
  pop %r14
  pop %r13
  pop %r12
  ret
#else
  mov $17,%eax
  xor %ecx,%ecx
  xor %edx,%edx
  test %rdi,%rdi
  jle 3f
2:mov %rcx,%rsi
  sub %rax,%rsi
  shl $5,%rax
  add %rsi,%rax
  and $0xffffff,%eax
  add %rax,%rdx
  inc %rcx
  cmp %rdi,%rcx
  jl 2b
3:add %rdx,%rax
  ret
#endif
#endif
.section .note.GNU-stack,"",@progbits
